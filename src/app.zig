//! Transport-independent request dispatch and middleware.
const std = @import("std");
const http = @import("http.zig");
const router = @import("router.zig");

pub const Context = struct {
    allocator: std.mem.Allocator,
    request: http.Request,
    params: router.Params = .{},
    /// Named route only, for application logging/metrics.
    operation_id: ?[]const u8 = null,

    pub fn param(self: *const Context, name: []const u8) ?[]const u8 {
        return self.params.get(name);
    }
};

pub const Handler = *const fn (*Context) anyerror!http.Response;
pub const Middleware = *const fn (*Context, Next) anyerror!http.Response;

pub const Route = struct {
    method: http.Method,
    pattern: []const u8,
    handler: Handler,
    /// Stable application operation name for future generated contracts.
    operation_id: ?[]const u8 = null,
};

pub const Next = struct {
    middleware: []const Middleware,
    handler: Handler,

    /// Each middleware calls run at most once or returns its own response.
    pub fn run(self: Next, ctx: *Context) anyerror!http.Response {
        if (self.middleware.len == 0) return self.handler(ctx);
        return self.middleware[0](ctx, .{
            .middleware = self.middleware[1..],
            .handler = self.handler,
        });
    }
};

pub const App = struct {
    routes: []const Route,
    middleware: []const Middleware,

    /// The caller owns and must keep both tables immutable for the lifetime of App.
    pub fn init(routes: []const Route, middleware: []const Middleware) !App {
        if (middleware.len > 32) return error.TooManyMiddleware;
        for (routes, 0..) |route, i| {
            const score = try router.validate(route.pattern);
            if (route.operation_id) |id| {
                if (!http.isToken(id)) return error.InvalidOperationId;
            }
            for (routes[0..i]) |previous| {
                if (route.operation_id != null and previous.operation_id != null and
                    std.mem.eql(u8, route.operation_id.?, previous.operation_id.?)) return error.DuplicateOperationId;
                if (route.method == previous.method and score == try router.validate(previous.pattern) and
                    router.overlaps(route.pattern, previous.pattern)) return error.AmbiguousRoute;
            }
        }
        return .{ .routes = routes, .middleware = middleware };
    }

    const Match = struct {
        route: Route,
        params: router.Params,
        score: usize,
    };

    fn resolve(self: App, method: http.Method, path: []const u8) ?Match {
        var best: ?Match = null;
        for (self.routes) |route| {
            if (route.method != method) continue;
            const params = router.match(route.pattern, path) orelse continue;
            const score = router.validate(route.pattern) catch unreachable;
            if (best == null or score > best.?.score) best = .{ .route = route, .params = params, .score = score };
        }
        return best;
    }

    fn unmatched(self: App, allocator: std.mem.Allocator, path: []const u8) !http.Response {
        var allow: std.ArrayList(u8) = .empty;
        errdefer allow.deinit(allocator);
        // Enum traversal gives deterministic ordering and deduplicates methods.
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

    /// Uses the caller's dispatch allocator for all transient output. The HTTP
    /// adapter supplies a per-request arena. Embedders must provide equivalent
    /// lifetime management. Errors are not disclosed to clients.
    pub fn handle(self: App, allocator: std.mem.Allocator, request: http.Request) http.Response {
        const selected = self.resolve(request.method, request.path) orelse
            (if (request.method == .HEAD) self.resolve(.GET, request.path) else null);
        const found = selected orelse return self.unmatched(allocator, request.path) catch
            http.Response.text("Internal server error").withStatus(.internal_server_error);
        var context: Context = .{
            .allocator = allocator,
            .request = request,
            .params = found.params,
            .operation_id = found.route.operation_id,
        };
        const next: Next = .{ .middleware = self.middleware, .handler = found.route.handler };
        return next.run(&context) catch http.Response.text("Internal server error").withStatus(.internal_server_error);
    }
};

fn literal(_: *Context) !http.Response {
    return http.Response.text("literal");
}

fn dynamic(ctx: *Context) !http.Response {
    return http.Response.text(ctx.param("id").?);
}

fn fail(_: *Context) !http.Response {
    return error.PrivateFailure;
}

fn deny(_: *Context, _: Next) !http.Response {
    return http.Response.text("Denied").withStatus(.forbidden);
}

fn wrap(ctx: *Context, next: Next) !http.Response {
    var response = try next.run(ctx);
    response.headers = &.{.{ .name = "x-kokow", .value = "middleware" }};
    return response;
}

test "static routes take precedence, params, HEAD fallback and 405" {
    const routes: []const Route = &.{
        .{ .method = .GET, .pattern = "/users/:id", .handler = dynamic },
        .{ .method = .GET, .pattern = "/users/me", .handler = literal },
    };
    const app = try App.init(routes, &.{wrap});
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const result = app.handle(a, try http.Request.init(.GET, "/users/me", &.{}, ""));
    try std.testing.expectEqualStrings("literal", result.body);
    try std.testing.expectEqualStrings("x-kokow", result.headers[0].name);
    try std.testing.expectEqualStrings("42", app.handle(a, try http.Request.init(.HEAD, "/users/42", &.{}, "")).body);
    const wrong_method = app.handle(a, try http.Request.init(.POST, "/users/42", &.{}, ""));
    try std.testing.expectEqual(http.Status.method_not_allowed, wrong_method.status);
    try std.testing.expect(std.mem.find(u8, wrong_method.headers[0].value, "GET") != null);
    try std.testing.expect(std.mem.find(u8, wrong_method.headers[0].value, "HEAD") != null);
    try std.testing.expectEqual(http.Status.not_found, app.handle(a, try http.Request.init(.GET, "/missing", &.{}, "")).status);
}

test "ambiguous paths and duplicate operations rejected" {
    try std.testing.expectError(error.AmbiguousRoute, App.init(&.{
        .{ .method = .GET, .pattern = "/a/:id", .handler = literal },
        .{ .method = .GET, .pattern = "/:id/b", .handler = literal },
    }, &.{}));
    try std.testing.expectError(error.DuplicateOperationId, App.init(&.{
        .{ .method = .GET, .pattern = "/a", .handler = literal, .operation_id = "fetch" },
        .{ .method = .POST, .pattern = "/b", .handler = literal, .operation_id = "fetch" },
    }, &.{}));
}

test "middleware short circuit and error mapping" {
    const routes: []const Route = &.{.{ .method = .GET, .pattern = "/", .handler = fail }};
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const request = try http.Request.init(.GET, "/", &.{}, "");
    const denied = try App.init(routes, &.{deny});
    try std.testing.expectEqual(http.Status.forbidden, denied.handle(arena.allocator(), request).status);
    const direct = try App.init(routes, &.{});
    const failed = direct.handle(arena.allocator(), request);
    try std.testing.expectEqual(http.Status.internal_server_error, failed.status);
    try std.testing.expectEqualStrings("Internal server error", failed.body);
}
