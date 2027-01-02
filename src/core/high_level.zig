//! Ergonomic application facade built on the canonical builder/runtime.
//!
//! This layer deliberately owns no second router or runtime. It only supplies
//! safe defaults and forwards registration to `builder.Builder`.
const std = @import("std");
const application = @import("application.zig");
const builder_mod = @import("builder.zig");
const config_mod = @import("config.zig");
const http = @import("../http/root.zig");
const lifecycle = @import("lifecycle.zig");
const module = @import("module.zig");
const observability = @import("../observability/events.zig");
const routing = @import("../routing/routing.zig");
const runtime_server = @import("../runtime/server.zig");
const openapi = @import("openapi.zig");
const health = @import("../runtime/health.zig");

/// The generated API description; its address is stable for the route handler.
const ApiDocument = struct { json: []const u8 = "" };

fn serveDocument(ctx: *application.Context) !http.Response {
    const document = ctx.service(ApiDocument) orelse return error.NotFound;
    return .{ .content_type = "application/json", .body = document.json };
}

pub const Options = struct {
    host: []const u8 = "127.0.0.1",
    port: u16 = 8080,
    config: config_mod.Config = .{},
};

pub const Application = struct {
    builder: builder_mod.Builder,
    options: Options,
    cors: ?http.CorsPolicy = null,
    health_state: ?*health.State = null,
    observability_hooks: observability.Hooks = .{},
    external_observability: ?*observability.Hooks = null,
    error_handler: ?application.ErrorHandler = null,
    openapi_info: ?openapi.Info = null,
    document: ?*ApiDocument = null,

    pub fn init(allocator: std.mem.Allocator) !Application {
        return initWithOptions(allocator, .{});
    }

    pub fn initWithOptions(allocator: std.mem.Allocator, options: Options) !Application {
        return .{
            .builder = try builder_mod.Builder.init(allocator, options.config),
            .options = options,
        };
    }

    pub fn deinit(self: *Application) void {
        if (self.document) |document| {
            self.builder.allocator.free(document.json);
            self.builder.allocator.destroy(document);
            self.document = null;
        }
        self.builder.deinit();
    }

    pub fn route(self: *Application, method: http.Method, pattern: []const u8, handler: application.Handler) !void {
        try self.builder.addRoute(.{ .method = method, .pattern = pattern, .handler = handler });
    }

    pub fn routeNamed(
        self: *Application,
        method: http.Method,
        pattern: []const u8,
        handler: application.Handler,
        name: []const u8,
        operation_id: ?[]const u8,
    ) !void {
        try self.builder.addRoute(.{
            .method = method,
            .pattern = pattern,
            .handler = handler,
            .name = name,
            .operation_id = operation_id,
        });
    }

    pub fn getNamed(self: *Application, pattern: []const u8, handler: application.Handler, name: []const u8, operation_id: ?[]const u8) !void {
        return self.routeNamed(.GET, pattern, handler, name, operation_id);
    }

    pub fn postNamed(self: *Application, pattern: []const u8, handler: application.Handler, name: []const u8, operation_id: ?[]const u8) !void {
        return self.routeNamed(.POST, pattern, handler, name, operation_id);
    }

    pub fn putNamed(self: *Application, pattern: []const u8, handler: application.Handler, name: []const u8, operation_id: ?[]const u8) !void {
        return self.routeNamed(.PUT, pattern, handler, name, operation_id);
    }

    pub fn patchNamed(self: *Application, pattern: []const u8, handler: application.Handler, name: []const u8, operation_id: ?[]const u8) !void {
        return self.routeNamed(.PATCH, pattern, handler, name, operation_id);
    }

    pub fn deleteNamed(self: *Application, pattern: []const u8, handler: application.Handler, name: []const u8, operation_id: ?[]const u8) !void {
        return self.routeNamed(.DELETE, pattern, handler, name, operation_id);
    }

    pub fn get(self: *Application, pattern: []const u8, handler: application.Handler) !void {
        return self.route(.GET, pattern, handler);
    }

    /// Registers a route with a description for the API document, for example
    /// `.{ .summary = "Create a user", .body = CreateUser, .response = User, .status = 201 }`.
    pub fn describe(self: *Application, method: http.Method, pattern: []const u8, handler: application.Handler, comptime spec: anytype) !void {
        try self.builder.addRoute(.{ .method = method, .pattern = pattern, .handler = handler, .doc = http.operation.describe(spec) });
    }

    /// Replaces the response for a handler error. Returning `null` keeps the
    /// default JSON answer.
    pub fn onError(self: *Application, hook: application.ErrorHandler) void {
        self.error_handler = hook;
    }

    /// Serves an OpenAPI document generated from the registered routes.
    pub fn serveOpenApi(self: *Application, info: openapi.Info) !void {
        if (self.openapi_info != null) return error.OpenApiAlreadyServed;
        const document = try self.builder.allocator.create(ApiDocument);
        errdefer self.builder.allocator.destroy(document);
        document.* = .{};
        try self.builder.provide(ApiDocument, document);
        try self.builder.addRoute(.{ .method = .GET, .pattern = info.path, .handler = serveDocument });
        self.document = document;
        self.openapi_info = info;
    }

    pub fn post(self: *Application, pattern: []const u8, handler: application.Handler) !void {
        return self.route(.POST, pattern, handler);
    }

    pub fn put(self: *Application, pattern: []const u8, handler: application.Handler) !void {
        return self.route(.PUT, pattern, handler);
    }

    pub fn patch(self: *Application, pattern: []const u8, handler: application.Handler) !void {
        return self.route(.PATCH, pattern, handler);
    }

    pub fn delete(self: *Application, pattern: []const u8, handler: application.Handler) !void {
        return self.route(.DELETE, pattern, handler);
    }

    /// Creates a compile-time route group. The group owns no routes; each
    /// helper forwards one immutable route to the canonical builder and
    /// attaches only the group's middleware to that route.
    pub fn group(self: *Application, comptime prefix: []const u8, comptime scoped: []const application.Middleware) RouteGroup(prefix, scoped) {
        return .{ .application = self };
    }

    pub fn use(self: *Application, middleware: application.Middleware) !void {
        return self.builder.use(middleware);
    }

    /// Installs the same transport-independent CORS policy used by the
    /// low-level App. Policy validation happens during configuration and the
    /// immutable runtime receives the policy before it can dispatch traffic.
    pub fn withCors(self: *Application, policy: http.CorsPolicy) !void {
        try policy.validate();
        self.cors = policy;
    }

    /// Registers an application-owned health state for runtime lifecycle
    /// transitions. Route exposure is provided by the stable-root
    /// `mountHealthProbes` helper so core does not own endpoint policy.
    pub fn withHealthState(self: *Application, state: *health.State) !void {
        try self.builder.provide(health.State, state);
        self.health_state = state;
    }

    /// Uses an application-owned observability hook for requests served by
    /// `run`. The hook and its sink/metrics owners must outlive the runtime.
    pub fn withObservability(self: *Application, hooks: *observability.Hooks) void {
        self.external_observability = hooks;
    }

    /// Enables the canonical process-local metrics counters for `run`.
    pub fn withMetrics(self: *Application, metrics: *observability.Metrics) void {
        self.observability_hooks.metrics = metrics;
        self.external_observability = &self.observability_hooks;
    }

    pub fn provide(self: *Application, comptime T: type, value: *T) !void {
        return self.builder.provide(T, value);
    }

    pub fn addModule(self: *Application, definition: module.Definition) !void {
        return self.builder.addModule(definition);
    }

    pub fn addLifecycleHook(self: *Application, hook: lifecycle.Hook) !void {
        return self.builder.addLifecycleHook(hook);
    }

    pub fn resolve(self: *const Application, comptime T: type) ?*T {
        return self.builder.resolve(T);
    }

    pub fn build(self: *Application) !builder_mod.Runtime {
        var runtime = try self.builder.build();
        errdefer runtime.deinit() catch {};
        if (self.cors) |policy| runtime.app = try runtime.app.withCors(policy);
        runtime.app.on_error = self.error_handler;
        if (self.openapi_info) |info| self.document.?.json = try openapi.generate(self.builder.allocator, info, runtime.routes);
        return runtime;
    }

    /// Build, start, serve and shut down the canonical runtime with localhost
    /// defaults. Advanced users can call `build` and `w.server` directly.
    pub fn run(self: *Application, process_init: std.process.Init) !void {
        return self.runWithShutdown(process_init, null);
    }

    /// Install a process signal bridge and serve until supervisor shutdown.
    /// Use an explicit controller instead for a custom service manager.
    pub fn runWithSignals(self: *Application, process_init: std.process.Init) !void {
        var controller = runtime_server.ShutdownController.init(process_init.io);
        var bridge = try @import("../runtime/signals.zig").ProcessSignals.install(&controller);
        defer bridge.deinit();
        return self.runWithShutdown(process_init, &controller);
    }

    /// Runs the application with an optional externally-owned shutdown
    /// controller. A signal/service adapter can call `request()` from another
    /// thread; the canonical server then stops accepting and drains queued
    /// connections before this function returns.
    pub fn runWithShutdown(
        self: *Application,
        process_init: std.process.Init,
        shutdown: ?*runtime_server.ShutdownController,
    ) !void {
        var runtime = try self.build();
        defer runtime.deinit() catch {};
        try runtime.start();
        defer runtime.shutdown() catch {};

        const address = try std.Io.net.IpAddress.parse(self.options.host, self.options.port);
        var server_options = runtime_server.Options.fromConfig(runtime.config);
        server_options.health = self.health_state;
        server_options.observability = self.external_observability;
        try runtime_server.serveWithShutdown(
            process_init.io,
            process_init.gpa,
            address,
            .{ .context = @ptrCast(@constCast(&runtime.app)), .dispatch = dispatch },
            server_options,
            shutdown,
        );
    }

    fn dispatch(
        context: *anyopaque,
        allocator: std.mem.Allocator,
        request: http.Request,
        token: *const @import("../runtime/cancellation.zig").Token,
        request_deadline: *const @import("../runtime/deadline.zig").Deadline,
        io: ?std.Io,
    ) http.Response {
        const app: *const application.App = @ptrCast(@alignCast(context));
        return app.handleWithRuntime(allocator, request, token, request_deadline, io);
    }
};

pub fn RouteGroup(comptime prefix: []const u8, comptime scoped: []const application.Middleware) type {
    return struct {
        application: *Application,

        /// Like `Application.describe`, under this group's prefix and middleware.
        pub fn describe(self: @This(), method: http.Method, comptime suffix: []const u8, handler: application.Handler, comptime spec: anytype) !void {
            var value = (routing.Group{ .prefix = prefix, .middleware = scoped }).route(method, suffix, handler, null);
            value.doc = http.operation.describe(spec);
            return self.application.builder.addRoute(value);
        }

        pub fn route(self: @This(), method: http.Method, comptime suffix: []const u8, handler: application.Handler) !void {
            return self.application.builder.addRoute((routing.Group{ .prefix = prefix, .middleware = scoped }).route(method, suffix, handler, null));
        }

        pub fn routeNamed(self: @This(), method: http.Method, comptime suffix: []const u8, handler: application.Handler, name: []const u8, operation_id: ?[]const u8) !void {
            return self.application.builder.addRoute((routing.Group{ .prefix = prefix, .middleware = scoped }).namedRoute(method, suffix, handler, name, operation_id));
        }

        pub fn get(self: @This(), comptime suffix: []const u8, handler: application.Handler) !void {
            return self.route(.GET, suffix, handler);
        }

        pub fn post(self: @This(), comptime suffix: []const u8, handler: application.Handler) !void {
            return self.route(.POST, suffix, handler);
        }

        pub fn put(self: @This(), comptime suffix: []const u8, handler: application.Handler) !void {
            return self.route(.PUT, suffix, handler);
        }

        pub fn patch(self: @This(), comptime suffix: []const u8, handler: application.Handler) !void {
            return self.route(.PATCH, suffix, handler);
        }

        pub fn delete(self: @This(), comptime suffix: []const u8, handler: application.Handler) !void {
            return self.route(.DELETE, suffix, handler);
        }

        pub fn getNamed(self: @This(), comptime suffix: []const u8, handler: application.Handler, name: []const u8, operation_id: ?[]const u8) !void {
            return self.routeNamed(.GET, suffix, handler, name, operation_id);
        }

        pub fn postNamed(self: @This(), comptime suffix: []const u8, handler: application.Handler, name: []const u8, operation_id: ?[]const u8) !void {
            return self.routeNamed(.POST, suffix, handler, name, operation_id);
        }
    };
}

test "high-level facade forwards registration and preserves runtime ownership" {
    const handler = struct {
        fn run(_: *application.Context) !http.Response {
            return http.Response.text("ok");
        }
    }.run;

    var app = try Application.init(std.testing.allocator);
    defer app.deinit();
    try app.get("/", handler);
    try app.post("/", handler);
    try app.put("/", handler);
    try app.patch("/", handler);
    try app.delete("/", handler);
    var value: u32 = 42;
    try app.provide(u32, &value);
    var runtime = try app.build();
    defer runtime.deinit() catch unreachable;
    try std.testing.expectEqual(@as(?*u32, &value), runtime.app.services.?.resolve(u32));
}

test "typed input, error mapping and the generated API document work together" {
    const Create = struct {
        name: []const u8,
        pub const rules = .{ .name = .{ .min_len = 2 } };
    };
    const handlers = struct {
        fn create(ctx: *application.Context) !http.Response {
            const dto = try ctx.body(Create);
            return (try ctx.json(dto)).withStatus(.created);
        }
        fn find(ctx: *application.Context) !http.Response {
            const id = try ctx.paramAs(u32, "id");
            if (id != 1) return error.NotFound;
            return ctx.text("found");
        }
        fn broken(_: *application.Context) !http.Response {
            return error.DatabaseExploded;
        }
    };
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var app = try Application.init(std.testing.allocator);
    defer app.deinit();
    const users = app.group("/users", &.{});
    try users.describe(.POST, "", handlers.create, .{ .summary = "Create \"user\"", .body = Create, .response = Create, .status = 201 });
    try users.get("/:id", handlers.find);
    try app.get("/broken", handlers.broken);
    try app.serveOpenApi(.{ .title = "Test" });
    var runtime = try app.build();
    defer runtime.deinit() catch unreachable;

    const Case = struct { method: http.Method, target: []const u8, body: []const u8, status: http.Status, contains: []const u8 };
    for ([_]Case{
        .{ .method = .POST, .target = "/users", .body = "{\"name\":\"An\"}", .status = .created, .contains = "An" },
        .{ .method = .POST, .target = "/users", .body = "{\"name\":\"A\"}", .status = .bad_request, .contains = "\"field\":\"name\",\"rule\":\"min_len\"" },
        .{ .method = .POST, .target = "/users", .body = "{", .status = .bad_request, .contains = "Bad Request" },
        .{ .method = .GET, .target = "/users/x", .body = "", .status = .bad_request, .contains = "\"field\":\"id\"" },
        .{ .method = .GET, .target = "/users/2", .body = "", .status = .not_found, .contains = "Not Found" },
        .{ .method = .GET, .target = "/broken", .body = "", .status = .internal_server_error, .contains = "Internal server error" },
    }) |case| {
        const response = runtime.app.handle(arena.allocator(), try http.Request.init(case.method, case.target, &.{}, case.body));
        try std.testing.expectEqual(case.status, response.status);
        try std.testing.expect(std.mem.find(u8, response.body, case.contains) != null);
        try std.testing.expect(std.mem.find(u8, response.body, "Exploded") == null);
    }

    const document = runtime.app.handle(arena.allocator(), try http.Request.init(.GET, "/openapi.json", &.{}, ""));
    const parsed = try std.json.parseFromSlice(std.json.Value, arena.allocator(), document.body, .{});
    const paths = parsed.value.object.get("paths").?.object;
    try std.testing.expectEqual(3, paths.count());
    const post = paths.get("/users").?.object.get("post").?.object;
    try std.testing.expect(post.get("requestBody") != null);
    try std.testing.expect(post.get("responses").?.object.get("201") != null);
    try std.testing.expect(paths.get("/users/{id}") != null);
}

test "high-level defaults bind to loopback" {
    const options = Options{};
    try std.testing.expectEqualStrings("127.0.0.1", options.host);
    try std.testing.expectEqual(@as(u16, 8080), options.port);
}

test "high-level route groups compose prefixes, middleware and named URLs" {
    const handler = struct {
        fn run(ctx: *application.Context) !http.Response {
            return http.Response.text(ctx.param("id") orelse "group");
        }
    }.run;
    const scoped = struct {
        fn run(ctx: *application.Context, next: application.Next) !http.Response {
            const response = try next.run(ctx);
            return response.withStatus(.accepted);
        }
    }.run;

    var app = try Application.init(std.testing.allocator);
    defer app.deinit();
    const api = app.group("/api", &.{scoped});
    try api.getNamed("/users/:id", handler, "user.show", "user_show");
    try api.post("/users", handler);
    try api.put("/users/:id", handler);
    try api.patch("/users/:id", handler);
    try api.delete("/users/:id", handler);

    var runtime = try app.build();
    defer runtime.deinit() catch unreachable;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const response = runtime.app.handle(arena.allocator(), try http.Request.init(.GET, "/api/users/42", &.{}, ""));
    try std.testing.expectEqual(http.Status.accepted, response.status);
    try std.testing.expectEqualStrings("42", response.body);
    var values: routing.Params = .{};
    values.values[0] = .{ .name = "id", .value = "42" };
    values.len = 1;
    const url = try runtime.app.urlFor(arena.allocator(), "user.show", values);
    try std.testing.expectEqualStrings("/api/users/42", url);
}

test "high-level facade installs the canonical CORS policy" {
    const handler = struct {
        fn run(_: *application.Context) !http.Response {
            return http.Response.text("ok");
        }
    }.run;

    var app = try Application.init(std.testing.allocator);
    defer app.deinit();
    try app.withCors(.{ .allow_origin = "https://example.test" });
    try app.get("/", handler);
    var runtime = try app.build();
    defer runtime.deinit() catch unreachable;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const response = runtime.app.handle(arena.allocator(), try http.Request.init(.GET, "/", &.{.{ .name = "Origin", .value = "https://example.test" }}, ""));
    try std.testing.expectEqual(http.Status.ok, response.status);
    try std.testing.expectEqualStrings("https://example.test", response.headers[0].value);
}
