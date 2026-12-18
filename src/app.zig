//! Transport-independent request dispatch and middleware.
const std = @import("std");
const http = @import("http.zig");
const router = @import("router.zig");
const service_registry = @import("core/services.zig");
const cancellation = @import("runtime/cancellation.zig");
const deadline = @import("runtime/deadline.zig");

pub const Context = struct {
    allocator: std.mem.Allocator,
    request: http.Request,
    params: router.Params = .{},
    /// Named route only, for application logging/metrics.
    operation_id: ?[]const u8 = null,
    services: ?*const service_registry.Registry = null,
    cancellation: ?*const cancellation.Token = null,
    deadline: ?*const deadline.Deadline = null,
    io: ?std.Io = null,

    pub fn param(self: *const Context, name: []const u8) ?[]const u8 {
        return self.params.get(name);
    }

    pub fn service(self: *const Context, comptime T: type) ?*T {
        const registry = self.services orelse return null;
        return registry.resolve(T);
    }

    pub fn check(self: *const Context) !void {
        if (self.cancellation) |token| try token.check();
        if (self.deadline) |value| if (value.when != null) try value.check(self.io orelse return error.DeadlineUnavailable);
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
    /// Applied after global middleware and only after this route matches.
    middleware: []const Middleware = &.{},
};

/// A compile-time route group. Prefixes and middleware are composed before
/// startup, so request dispatch does not allocate or rebuild route patterns.
pub const Group = struct {
    prefix: []const u8,
    middleware: []const Middleware = &.{},

    pub fn route(comptime self: Group, method: http.Method, comptime suffix: []const u8, handler: Handler, operation_id: ?[]const u8) Route {
        return .{
            .method = method,
            .pattern = self.prefix ++ suffix,
            .handler = handler,
            .operation_id = operation_id,
            .middleware = self.middleware,
        };
    }

    pub fn nested(comptime self: Group, comptime suffix: []const u8, comptime middleware: []const Middleware) Group {
        return .{
            .prefix = self.prefix ++ suffix,
            .middleware = self.middleware ++ middleware,
        };
    }
};

pub fn group(comptime prefix: []const u8, comptime middleware: []const Middleware) Group {
    return .{ .prefix = prefix, .middleware = middleware };
}

pub const Next = struct {
    middleware: []const Middleware,
    route_middleware: []const Middleware = &.{},
    handler: Handler,

    /// Each middleware calls run at most once or returns its own response.
    pub fn run(self: Next, ctx: *Context) anyerror!http.Response {
        if (self.middleware.len != 0) return self.middleware[0](ctx, .{
            .middleware = self.middleware[1..],
            .route_middleware = self.route_middleware,
            .handler = self.handler,
        });
        if (self.route_middleware.len != 0) return self.route_middleware[0](ctx, .{
            .middleware = &.{},
            .route_middleware = self.route_middleware[1..],
            .handler = self.handler,
        });
        return self.handler(ctx);
    }
};

pub const App = struct {
    routes: []const Route,
    middleware: []const Middleware,
    services: ?*const service_registry.Registry = null,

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

    pub fn withServices(self: App, services: *const service_registry.Registry) App {
        var result = self;
        result.services = services;
        return result;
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
        var context: Context = .{
            .allocator = allocator,
            .request = request,
            .params = found.params,
            .operation_id = found.route.operation_id,
            .services = self.services,
            .cancellation = token,
            .deadline = request_deadline,
            .io = io,
        };
        const next: Next = .{
            .middleware = self.middleware,
            .route_middleware = found.route.middleware,
            .handler = found.route.handler,
        };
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

fn runtimeAware(ctx: *Context) !http.Response {
    try ctx.check();
    if (ctx.io == null or ctx.cancellation == null or ctx.deadline == null)
        return error.MissingRuntimeContext;
    return http.Response.text("runtime");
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

test "runtime context carries cancellation and deadline contracts" {
    const app = try App.init(&.{.{ .method = .GET, .pattern = "/", .handler = runtimeAware }}, &.{});
    var token = cancellation.Token{};
    const request_deadline = deadline.Deadline.none();
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const request = try http.Request.init(.GET, "/", &.{}, "");
    const live = app.handleWithRuntime(arena.allocator(), request, &token, &request_deadline, std.testing.io);
    try std.testing.expectEqualStrings("runtime", live.body);
    token.cancel();
    try std.testing.expectEqual(http.Status.internal_server_error, app.handleWithRuntime(
        arena.allocator(),
        request,
        &token,
        &request_deadline,
        std.testing.io,
    ).status);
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

test "route groups compose prefixes and scoped middleware" {
    const route_only = struct {
        fn apply(ctx: *Context, next: Next) !http.Response {
            var response = try next.run(ctx);
            response.headers = &.{.{ .name = "x-route", .value = "yes" }};
            return response;
        }
    }.apply;
    const api = comptime group("/api", &.{});
    const v1 = comptime api.nested("/v1", &.{route_only});
    const routes = [_]Route{v1.route(.GET, "/health", literal, "apiHealth")};
    const app = try App.init(&routes, &.{});
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const response = app.handle(arena.allocator(), try http.Request.init(.GET, "/api/v1/health", &.{}, ""));
    try std.testing.expectEqualStrings("yes", response.headers[0].value);
}
