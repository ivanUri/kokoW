//! Transport-independent application assembly and dispatch.
//!
//! App borrows immutable route and middleware tables supplied by the builder.
//! It owns no request bytes or handler state. The caller owns all tables for
//! the lifetime of App; runtime ownership transfer remains in Builder.
const std = @import("std");
const http = @import("../http/root.zig");
const routing = @import("../routing/router.zig");
const middleware = @import("../middleware/chain.zig");
const context = @import("../middleware/context.zig");
const services = @import("../services/registry.zig");
const cancellation = @import("../runtime/cancellation.zig");
const deadline = @import("../runtime/deadline.zig");

pub const Context = context.Context;
pub const Handler = middleware.Handler;
pub const Middleware = middleware.Middleware;
pub const Next = middleware.Next;

pub const Route = routing.Route;
pub const Group = routing.Group;
pub const group = routing.group;

pub const App = struct {
    routes: []const Route,
    middleware: []const Middleware,
    services: ?*const services.Registry = null,

    /// Validates all borrowed route metadata before returning an immutable App.
    pub fn init(routes: []const Route, middleware_table: []const Middleware) !App {
        if (middleware_table.len > 32) return error.TooManyMiddleware;
        for (routes, 0..) |route, index| {
            const score = try routing.validate(route.pattern);
            if (route.operation_id) |id| {
                if (!http.isToken(id)) return error.InvalidOperationId;
            }
            for (routes[0..index]) |previous| {
                if (route.operation_id != null and previous.operation_id != null and
                    std.mem.eql(u8, route.operation_id.?, previous.operation_id.?)) return error.DuplicateOperationId;
                if (route.method == previous.method and score == try routing.validate(previous.pattern) and
                    routing.overlaps(route.pattern, previous.pattern)) return error.AmbiguousRoute;
            }
        }
        return .{ .routes = routes, .middleware = middleware_table };
    }

    pub fn withServices(self: App, registry: *const services.Registry) App {
        var result = self;
        result.services = registry;
        return result;
    }

    const Match = struct {
        route: Route,
        params: routing.Params,
        score: usize,
    };

    fn resolve(self: App, method: http.Method, path: []const u8) ?Match {
        var best: ?Match = null;
        for (self.routes) |route| {
            if (route.method != method) continue;
            const matched = routing.match(route.pattern, path) orelse continue;
            const score = routing.validate(route.pattern) catch unreachable;
            if (best == null or score > best.?.score) best = .{ .route = route, .params = matched, .score = score };
        }
        return best;
    }

    fn unmatched(self: App, allocator: std.mem.Allocator, path: []const u8) !http.Response {
        var allow: std.ArrayList(u8) = .empty;
        errdefer allow.deinit(allocator);
        inline for (std.meta.tags(http.Method)) |method| {
            if (self.resolve(method, path) != null or (method == .HEAD and self.resolve(.GET, path) != null)) {
                if (allow.items.len != 0) try allow.appendSlice(allocator, ", ");
                try allow.appendSlice(allocator, @tagName(method));
            }
        }
        if (allow.items.len == 0) return http.Response.text("Not found").withStatus(.not_found);
        const headers = try allocator.alloc(http.Header, 1);
        errdefer allocator.free(headers);
        headers[0] = .{ .name = "allow", .value = try allow.toOwnedSlice(allocator) };
        return .{ .status = .method_not_allowed, .body = "Method not allowed", .headers = headers };
    }

    /// Uses the caller's dispatch allocator for transient protocol output.
    /// Handler errors are deliberately converted to an internal error response
    /// so private failures and allocation details never cross the HTTP boundary.
    pub fn handle(self: App, allocator: std.mem.Allocator, request: http.Request) http.Response {
        return self.handleInternal(allocator, request, null, null, null);
    }

    pub fn handleWithRuntime(
        self: App,
        allocator: std.mem.Allocator,
        request: http.Request,
        token: *const cancellation.Token,
        request_deadline: *const deadline.Deadline,
        io: ?std.Io,
    ) http.Response {
        return self.handleInternal(allocator, request, token, request_deadline, io);
    }

    fn handleInternal(
        self: App,
        allocator: std.mem.Allocator,
        request: http.Request,
        token: ?*const cancellation.Token,
        request_deadline: ?*const deadline.Deadline,
        io: ?std.Io,
    ) http.Response {
        const selected = self.resolve(request.method, request.path) orelse
            (if (request.method == .HEAD) self.resolve(.GET, request.path) else null);
        const found = selected orelse return self.unmatched(allocator, request.path) catch
            http.Response.text("Internal server error").withStatus(.internal_server_error);
        var ctx: Context = .{
            .allocator = allocator,
            .request = request,
            .params = found.params,
            .operation_id = found.route.operation_id,
            .request_id = request.request_id,
            .trace_id = request.trace_id,
            .span_id = request.span_id,
            .services = self.services,
            .cancellation = token,
            .deadline = request_deadline,
            .io = io,
        };
        return (Next{
            .middleware = self.middleware,
            .route_middleware = found.route.middleware,
            .handler = found.route.handler,
        }).run(&ctx) catch http.Response.text("Internal server error").withStatus(.internal_server_error);
    }
};

test "application dispatch preserves static precedence, params and HEAD fallback" {
    const handler = struct {
        fn run(ctx: *Context) !http.Response {
            return http.Response.text(ctx.param("id") orelse "literal");
        }
    }.run;
    const routes: []const Route = &.{
        .{ .method = .GET, .pattern = "/users/:id", .handler = handler },
        .{ .method = .GET, .pattern = "/users/me", .handler = handler },
    };
    const app = try App.init(routes, &.{});
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const static_request = try http.Request.init(.GET, "/users/me", &.{}, "");
    try std.testing.expectEqualStrings("literal", app.handle(arena.allocator(), static_request).body);
    const head_request = try http.Request.init(.HEAD, "/users/42", &.{}, "");
    try std.testing.expectEqualStrings("42", app.handle(arena.allocator(), head_request).body);
}

test "application rejects ambiguous routes and maps handler errors" {
    const failing = struct {
        fn run(_: *Context) !http.Response {
            return error.PrivateFailure;
        }
    }.run;
    try std.testing.expectError(error.AmbiguousRoute, App.init(&.{
        .{ .method = .GET, .pattern = "/a/:id", .handler = failing },
        .{ .method = .GET, .pattern = "/:name/b", .handler = failing },
    }, &.{}));
    const app = try App.init(&.{.{ .method = .GET, .pattern = "/", .handler = failing }}, &.{});
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const response = app.handle(arena.allocator(), try http.Request.init(.GET, "/", &.{}, ""));
    try std.testing.expectEqual(http.Status.internal_server_error, response.status);
}
