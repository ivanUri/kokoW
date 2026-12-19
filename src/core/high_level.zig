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
const runtime_server = @import("../runtime/server.zig");

pub const Options = struct {
    host: []const u8 = "127.0.0.1",
    port: u16 = 8080,
    config: config_mod.Config = .{},
};

pub const Application = struct {
    builder: builder_mod.Builder,
    options: Options,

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

    pub fn get(self: *Application, pattern: []const u8, handler: application.Handler) !void {
        return self.route(.GET, pattern, handler);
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

    pub fn use(self: *Application, middleware: application.Middleware) !void {
        return self.builder.use(middleware);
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
        return self.builder.build();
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
        try runtime_server.serveWithShutdown(
            process_init.io,
            process_init.gpa,
            address,
            .{ .context = @ptrCast(@constCast(&runtime.app)), .dispatch = dispatch },
            runtime_server.Options.fromConfig(runtime.config),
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

test "high-level defaults bind to loopback" {
    const options = Options{};
    try std.testing.expectEqualStrings("127.0.0.1", options.host);
    try std.testing.expectEqual(@as(u16, 8080), options.port);
}
