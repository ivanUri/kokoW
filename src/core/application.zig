//! Transport-independent application assembly and dispatch.
//!
//! App borrows immutable route and middleware tables supplied by the builder.
//! It owns no request bytes or handler state. The caller owns all tables for
//! the lifetime of App; runtime ownership transfer remains in Builder.
const std = @import("std");
const builtin = @import("builtin");
const http = @import("../http/root.zig");
const routing = @import("../routing/routing.zig");
const middleware = @import("../middleware/chain.zig");
const context = @import("../middleware/context.zig");
const services = @import("../services/registry.zig");
const cancellation = @import("../runtime/cancellation.zig");
const deadline = @import("../runtime/deadline.zig");
const cors = @import("../http/cors.zig");
const query_path = @import("../routing/path.zig");

const log = std.log.scoped(.kokow);

/// The client only sees a generic 500, so this is where the cause is reported.
/// The query string is left out because it may carry credentials.
fn logFailure(stage: []const u8, request: http.Request, err: anyerror) void {
    const format = "{s} failed with error.{s}: {s} {f}";
    const path = std.zig.fmtString(request.path[0..@min(request.path.len, 256)]);
    const values = .{ stage, @errorName(err), @tagName(request.method), path };
    // Tests raise errors on purpose: an error log fails them, and any output makes
    // the build runner report a successful run as a failed command.
    if (builtin.is_test) log.debug(format, values) else log.err(format, values);
}

pub const Context = context.Context;
pub const Handler = middleware.Handler;
pub const Middleware = middleware.Middleware;
pub const Next = middleware.Next;

pub const Route = routing.Route;
pub const Group = routing.Group;
pub const group = routing.group;
pub const CorsPolicy = cors.Policy;

fn validPathValue(value: []const u8, wildcard: bool) bool {
    if (value.len == 0) return false;
    var index: usize = 0;
    while (index < value.len) : (index += 1) {
        const byte = value[index];
        if (byte <= 32 or byte == '#' or byte == '?' or (!wildcard and byte == '/')) return false;
        if (byte == '%') {
            if (index + 2 >= value.len) return false;
            const first = value[index + 1];
            const second = value[index + 2];
            const valid = (first >= '0' and first <= '9') or (first >= 'a' and first <= 'f') or (first >= 'A' and first <= 'F');
            const valid_second = (second >= '0' and second <= '9') or (second >= 'a' and second <= 'f') or (second >= 'A' and second <= 'F');
            if (!valid or !valid_second) return false;
            index += 2;
        }
    }
    return true;
}

pub const ErrorHandler = *const fn (*Context, anyerror) ?http.Response;

/// Errors a handler can return to answer with a status instead of a 500.
fn errorStatus(err: anyerror) ?http.Status {
    return switch (err) {
        error.BadRequest, error.ValidationFailed => .bad_request,
        error.Unauthorized => .unauthorized,
        error.Forbidden => .forbidden,
        error.NotFound => .not_found,
        error.Conflict => .conflict,
        error.PayloadTooLarge => .payload_too_large,
        error.UnprocessableEntity => .unprocessable_entity,
        error.TooManyRequests => .too_many_requests,
        error.ServiceUnavailable, error.PoolExhausted => .service_unavailable,
        else => null,
    };
}

fn defaultError(ctx: *Context, status: http.Status, err: anyerror) !http.Response {
    const message = switch (status) {
        .internal_server_error => "Internal server error",
        else => status.phrase() orelse "Error",
    };
    // A handler may have ignored an earlier validation failure.
    const failed = if (err == error.ValidationFailed) ctx.violation else null;
    const response = if (failed) |violation|
        try http.Response.json(ctx.allocator, .{ .@"error" = "validation failed", .field = violation.field, .rule = violation.rule })
    else
        try http.Response.json(ctx.allocator, .{ .@"error" = message });
    return response.withStatus(status);
}

pub const App = struct {
    fn errorResponse(self: App, ctx: *Context, err: anyerror) http.Response {
        const status = errorStatus(err);
        // 4xx outcomes are the client's; only the rest are worth an error log.
        if (status == null) logFailure("handler", ctx.request, err);
        if (self.on_error) |hook| if (hook(ctx, err)) |response| return response;
        return defaultError(ctx, status orelse .internal_server_error, err) catch
            http.Response.text("Internal server error").withStatus(.internal_server_error);
    }

    routes: []const Route,
    middleware: []const Middleware,
    services: ?*const services.Registry = null,
    cors: ?cors.Policy = null,
    index: ?*const routing.RouteIndex = null,
    /// Turns a handler error into a response; `null` from it keeps the default.
    on_error: ?ErrorHandler = null,

    /// Validates all borrowed route metadata before returning an immutable App.
    pub fn init(routes: []const Route, middleware_table: []const Middleware) !App {
        if (middleware_table.len > 32) return error.TooManyMiddleware;
        for (routes, 0..) |route, index| {
            _ = try routing.validate(route.pattern);
            if (route.operation_id) |id| {
                if (!http.isToken(id)) return error.InvalidOperationId;
            }
            if (route.name) |name| if (!http.isToken(name)) return error.InvalidRouteName;
            for (routes[0..index]) |previous| {
                if (route.operation_id != null and previous.operation_id != null and
                    std.mem.eql(u8, route.operation_id.?, previous.operation_id.?)) return error.DuplicateOperationId;
                if (route.name != null and previous.name != null and
                    std.mem.eql(u8, route.name.?, previous.name.?)) return error.DuplicateRouteName;
                if (route.method == previous.method and
                    try routing.ambiguityScore(route.pattern) == try routing.ambiguityScore(previous.pattern) and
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

    pub fn withIndex(self: App, index: *const routing.RouteIndex) App {
        var result = self;
        result.index = index;
        return result;
    }

    pub fn withCors(self: App, policy: cors.Policy) !App {
        try policy.validate();
        var result = self;
        result.cors = policy;
        return result;
    }

    const Match = struct {
        route: Route,
        params: routing.Params,
        score: usize,
    };

    fn resolve(self: App, method: http.Method, path: []const u8) ?Match {
        if (self.index) |index| {
            // For small applications, the already-sorted linear walk is
            // cheaper than hashing every path. Use the exact-route table once
            // the route set is large enough for the lookup to amortize.
            if (self.routes.len >= 32) {
                if (index.exactRoute(method, path)) |route_index| {
                    return .{ .route = self.routes[route_index], .params = .{}, .score = 0 };
                }
            }
            for (index.order) |route_index| {
                const route = self.routes[route_index];
                if (route.method != method) continue;
                const matched = routing.match(route.pattern, path) orelse continue;
                return .{
                    .route = route,
                    .params = matched,
                    // RouteIndex is sorted by descending specificity, so the
                    // first matching route is already the winner. Recomputing
                    // the pattern score here made every request rescan its
                    // route pattern even though build() had already done that
                    // work.
                    .score = 0,
                };
            }
            return null;
        }
        var best: ?Match = null;
        for (self.routes) |route| {
            if (route.method != method) continue;
            const matched = routing.match(route.pattern, path) orelse continue;
            const score = routing.specificity(route.pattern) catch unreachable;
            if (best == null or score > best.?.score) best = .{ .route = route, .params = matched, .score = score };
        }
        return best;
    }

    fn allowedMethods(self: App, allocator: std.mem.Allocator, path: []const u8) !?[]u8 {
        var allow: std.ArrayList(u8) = .empty;
        errdefer allow.deinit(allocator);
        inline for (std.meta.tags(http.Method)) |method| {
            if (self.resolve(method, path) != null or (method == .HEAD and self.resolve(.GET, path) != null)) {
                if (allow.items.len != 0) try allow.appendSlice(allocator, ", ");
                try allow.appendSlice(allocator, @tagName(method));
            }
        }
        if (allow.items.len == 0) return null;
        if (self.resolve(.OPTIONS, path) == null) {
            if (allow.items.len != 0) try allow.appendSlice(allocator, ", ");
            try allow.appendSlice(allocator, "OPTIONS");
        }
        return try allow.toOwnedSlice(allocator);
    }

    fn unmatched(self: App, allocator: std.mem.Allocator, path: []const u8) !http.Response {
        const methods = try self.allowedMethods(allocator, path);
        const allow = methods orelse return http.Response.text("Not found").withStatus(.not_found);
        const headers = try allocator.alloc(http.Header, 1);
        errdefer allocator.free(headers);
        headers[0] = .{ .name = "allow", .value = allow };
        return .{ .status = .method_not_allowed, .body = "Method not allowed", .headers = headers };
    }

    fn optionsResponse(self: App, allocator: std.mem.Allocator, path: []const u8) !?http.Response {
        const methods = try self.allowedMethods(allocator, path);
        const allow = methods orelse return null;
        const headers = try allocator.alloc(http.Header, 1);
        errdefer allocator.free(headers);
        headers[0] = .{ .name = "allow", .value = allow };
        return .{ .status = .no_content, .headers = headers };
    }

    fn applyCors(self: App, allocator: std.mem.Allocator, request: http.Request, response: http.Response, preflight: bool) !http.Response {
        const policy = self.cors orelse return response;
        try policy.validate();
        const origin = request.header("origin") orelse return response;
        if (!policy.originAllowed(origin)) {
            if (preflight) return http.Response.text("CORS origin denied").withStatus(.forbidden);
            // Caches must not hand this answer to an allowed origin.
            const varied = try allocator.alloc(http.Header, response.headers.len + 1);
            @memcpy(varied[0..response.headers.len], response.headers);
            varied[response.headers.len] = .{ .name = "vary", .value = "Origin" };
            var denied = response;
            denied.headers = varied;
            return denied;
        }
        if (preflight) {
            const requested_method = request.header("access-control-request-method") orelse
                return http.Response.text("CORS method missing").withStatus(.bad_request);
            if (!policy.allowsMethod(requested_method) or
                !policy.allowsHeaders(request.header("access-control-request-headers") orelse ""))
                return http.Response.text("CORS request denied").withStatus(.forbidden);
        }

        var extra: usize = 2;
        if (preflight) extra += 2;
        if (policy.allow_credentials) extra += 1;
        if (policy.max_age_seconds != null) extra += 1;
        const max_age = if (policy.max_age_seconds) |seconds|
            try std.fmt.allocPrint(allocator, "{d}", .{seconds})
        else
            null;
        errdefer if (max_age) |value| allocator.free(value);
        const headers = try allocator.alloc(http.Header, response.headers.len + extra);
        errdefer allocator.free(headers);
        @memcpy(headers[0..response.headers.len], response.headers);
        var index = response.headers.len;
        headers[index] = .{ .name = "access-control-allow-origin", .value = policy.allow_origin };
        index += 1;
        headers[index] = .{ .name = "vary", .value = "Origin" };
        index += 1;
        if (preflight) {
            headers[index] = .{ .name = "access-control-allow-methods", .value = policy.allow_methods };
            index += 1;
            if (policy.allow_headers.len != 0) {
                headers[index] = .{ .name = "access-control-allow-headers", .value = policy.allow_headers };
                index += 1;
            }
        }
        if (policy.allow_credentials) {
            headers[index] = .{ .name = "access-control-allow-credentials", .value = "true" };
            index += 1;
        }
        if (policy.max_age_seconds) |seconds| {
            _ = seconds;
            headers[index] = .{ .name = "access-control-max-age", .value = max_age.? };
        }
        var result = response;
        result.headers = headers[0 .. index + @intFromBool(policy.max_age_seconds != null)];
        return result;
    }

    pub fn urlFor(self: App, allocator: std.mem.Allocator, name: []const u8, values: routing.Params) ![]u8 {
        for (self.routes) |route| {
            if (route.name == null or !std.mem.eql(u8, route.name.?, name)) continue;
            var output: std.ArrayList(u8) = .empty;
            errdefer output.deinit(allocator);
            try output.append(allocator, '/');
            var parts = std.mem.splitScalar(u8, route.pattern[1..], '/');
            var first = true;
            while (parts.next()) |part| {
                if (!first) try output.append(allocator, '/');
                first = false;
                if (part.len > 0 and (part[0] == ':' or part[0] == '*')) {
                    const value = values.get(part[1..]) orelse return error.MissingRouteParameter;
                    if (!validPathValue(value, part[0] == '*')) return error.InvalidRouteParameter;
                    try output.appendSlice(allocator, value);
                } else {
                    try output.appendSlice(allocator, part);
                }
            }
            return output.toOwnedSlice(allocator);
        }
        return error.UnknownRouteName;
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
        // The transport has already validated the target grammar. The common
        // case contains no percent escapes, so it is safe to route against the
        // borrowed path directly and avoid one arena allocation plus a full
        // path copy on every request. Percent-escaped paths still go through
        // the canonical decoder to preserve the routing contract.
        const decoded_path = if (std.mem.indexOfScalar(u8, request.path, '%') == null)
            request.path
        else blk: {
            const decoded_path_buffer = allocator.alloc(u8, request.path.len) catch
                return http.Response.text("Internal server error").withStatus(.internal_server_error);
            break :blk routing.decodePath(request.path, decoded_path_buffer) catch
                return http.Response.text("Invalid path").withStatus(.bad_request);
        };
        var routed_request = request;
        routed_request.path = decoded_path;
        if (routed_request.method == .OPTIONS) {
            const response = self.optionsResponse(allocator, routed_request.path) catch
                return http.Response.text("Internal server error").withStatus(.internal_server_error);
            const preflight = response orelse return http.Response.text("Not found").withStatus(.not_found);
            return self.applyCors(allocator, routed_request, preflight, true) catch
                http.Response.text("Internal server error").withStatus(.internal_server_error);
        }
        const selected = self.resolve(routed_request.method, routed_request.path) orelse
            (if (routed_request.method == .HEAD) self.resolve(.GET, routed_request.path) else null);
        const found = selected orelse {
            const response = self.unmatched(allocator, routed_request.path) catch
                return http.Response.text("Internal server error").withStatus(.internal_server_error);
            return self.applyCors(allocator, routed_request, response, false) catch
                http.Response.text("Internal server error").withStatus(.internal_server_error);
        };
        // A response may borrow query text held by the context and is written
        // after this returns, so a context with a query lives in the request
        // arena. Without one nothing points into it and the stack is cheaper.
        var local: Context = undefined;
        const ctx = if (routed_request.query.len == 0) &local else allocator.create(Context) catch
            return http.Response.text("Internal server error").withStatus(.internal_server_error);
        ctx.* = .{
            .allocator = allocator,
            .request = routed_request,
            .params = found.params,
            .operation_id = found.route.operation_id,
            .request_id = routed_request.request_id,
            .trace_id = routed_request.trace_id,
            .span_id = routed_request.span_id,
            .services = self.services,
            .cancellation = token,
            .deadline = request_deadline,
            .io = io,
        };
        query_path.parseQuery(routed_request.query, &ctx.query_params) catch
            return http.Response.text("Invalid query").withStatus(.bad_request);
        const response = (Next{
            .middleware = self.middleware,
            .route_middleware = found.route.middleware,
            .handler = found.route.handler,
        }).run(ctx) catch |err| self.errorResponse(ctx, err);
        return self.applyCors(allocator, routed_request, response, false) catch |err| {
            logFailure("CORS processing", routed_request, err);
            // The handler's response is dropped here, so release it here.
            var dropped = response;
            dropped.deinit();
            return http.Response.text("Internal server error").withStatus(.internal_server_error);
        };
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

test "application keeps parameter routes ahead of wildcard fallbacks" {
    const handler = struct {
        fn run(_: *Context) !http.Response {
            return http.Response.text("ok");
        }
    }.run;
    const app = try App.init(&.{
        .{ .method = .GET, .pattern = "/files/:name", .handler = handler },
        .{ .method = .GET, .pattern = "/files/*path", .handler = handler },
    }, &.{});
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const response = app.handle(arena.allocator(), try http.Request.init(.GET, "/files/readme.txt", &.{}, ""));
    try std.testing.expectEqual(http.Status.ok, response.status);
}

test "application decodes unreserved path bytes without changing wildcard boundaries" {
    const handler = struct {
        fn run(ctx: *Context) !http.Response {
            return http.Response.text(ctx.param("value") orelse "missing");
        }
    }.run;
    const app = try App.init(&.{
        .{ .method = .GET, .pattern = "/users/:value", .handler = handler },
        .{ .method = .GET, .pattern = "/assets/*value", .handler = handler },
    }, &.{});
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const decoded = app.handle(arena.allocator(), try http.Request.init(.GET, "/users/%41lice", &.{}, ""));
    try std.testing.expectEqualStrings("Alice", decoded.body);
    const reserved = app.handle(arena.allocator(), try http.Request.init(.GET, "/assets/css%2Fapp.css", &.{}, ""));
    try std.testing.expectEqualStrings("css%2Fapp.css", reserved.body);
}

test "a response dropped by failed CORS processing releases its stream" {
    const State = struct {
        var released: usize = 0;
        fn write(_: *anyopaque, _: *std.Io.Writer) anyerror!void {}
        fn release(_: *anyopaque) void {
            released += 1;
        }
        fn run(_: *Context) !http.Response {
            return http.Response.streaming("text/plain", .{ .context = undefined, .write = write, .deinit = release });
        }
    };
    var app = try App.init(&.{.{ .method = .GET, .pattern = "/", .handler = State.run }}, &.{});
    // Bypass `withCors` validation to make the post-handler CORS step fail.
    app.cors = .{ .allow_origin = "" };
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const response = app.handle(arena.allocator(), try http.Request.init(.GET, "/", &.{}, ""));
    try std.testing.expectEqual(http.Status.internal_server_error, response.status);
    try std.testing.expectEqual(@as(usize, 1), State.released);
}

test "a response may borrow query text after the handler returns" {
    const handler = struct {
        fn run(ctx: *Context) !http.Response {
            return http.Response.text(ctx.query("q").?);
        }
    }.run;
    const app = try App.init(&.{.{ .method = .GET, .pattern = "/", .handler = handler }}, &.{});
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const response = app.handle(arena.allocator(), try http.Request.init(.GET, "/?q=borrowed-from-the-query", &.{}, ""));
    const scribble = struct {
        noinline fn run() void {
            var noise: [64 * 1024]u8 = @splat(0x55);
            std.mem.doNotOptimizeAway(&noise);
        }
    };
    scribble.run();
    try std.testing.expectEqualStrings("borrowed-from-the-query", response.body);
}
