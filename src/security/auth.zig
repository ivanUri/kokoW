//! Generic authentication/authorization gate for application middleware.
//!
//! KokoW owns the fail-closed request boundary, while applications provide the
//! actual credential verifier and authorization policy. No token format,
//! password store or identity provider is built into this module.
const http = @import("../http/root.zig");
const context = @import("../middleware/context.zig");
const chain = @import("../middleware/chain.zig");
const std = @import("std");

pub const Result = union(enum) {
    missing,
    invalid,
    authenticated: []const u8,
};

pub const AuthenticateFn = *const fn (http.Request) Result;
pub const AuthorizeFn = *const fn (http.Request, []const u8) bool;

pub const Guard = struct {
    authenticate: AuthenticateFn,
    authorize: ?AuthorizeFn = null,
    challenge: []const u8 = "Bearer",
};

pub const require: chain.Middleware = requireMiddleware;

fn unauthorized(allocator: std.mem.Allocator, challenge: []const u8) !http.Response {
    // Header table must survive the middleware stack frame until transport
    // serialization; challenge bytes are borrowed from the registered Guard.
    const response_headers = try allocator.alloc(http.Header, 1);
    response_headers[0] = .{ .name = "www-authenticate", .value = challenge };
    return .{ .status = .unauthorized, .body = "Unauthorized", .headers = response_headers };
}

fn requireMiddleware(ctx: *context.Context, next: chain.Next) anyerror!http.Response {
    const guard = ctx.service(Guard) orelse
        return http.Response.text("Authentication policy unavailable").withStatus(.internal_server_error);

    return switch (guard.authenticate(ctx.request)) {
        .missing, .invalid => try unauthorized(ctx.allocator, guard.challenge),
        .authenticated => |principal| blk: {
            if (guard.authorize) |authorize| {
                if (!authorize(ctx.request, principal))
                    break :blk http.Response.text("Forbidden").withStatus(.forbidden);
            }
            ctx.principal = principal;
            break :blk next.run(ctx);
        },
    };
}

test "authentication gate fails closed without a registered guard" {
    var ctx: context.Context = .{ .allocator = std.testing.allocator, .request = undefined };
    const response = try requireMiddleware(&ctx, .{
        .middleware = &.{},
        .handler = struct {
            fn run(_: *context.Context) !http.Response {
                return http.Response.text("handler");
            }
        }.run,
    });
    try std.testing.expectEqual(http.Status.internal_server_error, response.status);
}

test "authentication gate distinguishes missing, invalid and forbidden requests" {
    const callbacks = struct {
        fn missing(_: http.Request) Result {
            return .missing;
        }
        fn invalid(_: http.Request) Result {
            return .invalid;
        }
        fn authenticated(_: http.Request) Result {
            return .{ .authenticated = "alice" };
        }
        fn deny(_: http.Request, _: []const u8) bool {
            return false;
        }
        fn allow(_: http.Request, principal: []const u8) bool {
            return std.mem.eql(u8, principal, "alice");
        }
    };
    const handler = struct {
        fn run(ctx: *context.Context) !http.Response {
            return http.Response.text(ctx.principal orelse "missing-principal");
        }
    }.run;
    const request = try http.Request.init(.GET, "/private", &.{}, "");
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    var missing_guard = Guard{ .authenticate = callbacks.missing };
    var missing_registry = @import("../services/registry.zig").Registry.init(@import("std").testing.allocator);
    defer missing_registry.deinit();
    try missing_registry.provide(Guard, &missing_guard);
    var missing_ctx: context.Context = .{ .allocator = arena.allocator(), .request = request, .services = &missing_registry };
    const missing_response = try requireMiddleware(&missing_ctx, .{ .middleware = &.{}, .handler = handler });
    try std.testing.expectEqual(http.Status.unauthorized, missing_response.status);

    var invalid_guard = Guard{ .authenticate = callbacks.invalid };
    var invalid_registry = @import("../services/registry.zig").Registry.init(@import("std").testing.allocator);
    defer invalid_registry.deinit();
    try invalid_registry.provide(Guard, &invalid_guard);
    var invalid_ctx: context.Context = .{ .allocator = arena.allocator(), .request = request, .services = &invalid_registry };
    const invalid_response = try requireMiddleware(&invalid_ctx, .{ .middleware = &.{}, .handler = handler });
    try std.testing.expectEqual(http.Status.unauthorized, invalid_response.status);

    var forbidden_guard = Guard{ .authenticate = callbacks.authenticated, .authorize = callbacks.deny };
    var forbidden_registry = @import("../services/registry.zig").Registry.init(@import("std").testing.allocator);
    defer forbidden_registry.deinit();
    try forbidden_registry.provide(Guard, &forbidden_guard);
    var forbidden_ctx: context.Context = .{ .allocator = arena.allocator(), .request = request, .services = &forbidden_registry };
    const forbidden_response = try requireMiddleware(&forbidden_ctx, .{ .middleware = &.{}, .handler = handler });
    try std.testing.expectEqual(http.Status.forbidden, forbidden_response.status);

    var allowed_guard = Guard{ .authenticate = callbacks.authenticated, .authorize = callbacks.allow };
    var allowed_registry = @import("../services/registry.zig").Registry.init(@import("std").testing.allocator);
    defer allowed_registry.deinit();
    try allowed_registry.provide(Guard, &allowed_guard);
    var allowed_ctx: context.Context = .{ .allocator = arena.allocator(), .request = request, .services = &allowed_registry };
    const allowed_response = try requireMiddleware(&allowed_ctx, .{ .middleware = &.{}, .handler = handler });
    try std.testing.expectEqual(http.Status.ok, allowed_response.status);
    try std.testing.expectEqualStrings("alice", allowed_response.body);
    try std.testing.expectEqualStrings("alice", allowed_ctx.principal.?);
}
