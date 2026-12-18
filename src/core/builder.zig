//! Application builder and immutable runtime owner.
const std = @import("std");
const app = @import("application.zig");
const config = @import("config.zig");
const http = @import("../http/root.zig");
const lifecycle = @import("lifecycle.zig");
const module = @import("module.zig");
const routing = @import("../routing/routing.zig");
const services = @import("../services/registry.zig");

pub const State = enum {
    configuring,
    building,
    built,
    failed,
    deinitialized,
};

pub const Builder = struct {
    allocator: std.mem.Allocator,
    config: config.Config,
    routes: std.ArrayList(app.Route) = .empty,
    middleware: std.ArrayList(app.Middleware) = .empty,
    modules: module.Registry,
    services: services.Registry,
    lifecycle: lifecycle.Lifecycle,
    state: State = .configuring,

    pub fn init(allocator: std.mem.Allocator, settings: config.Config) !Builder {
        try settings.validate();
        return .{
            .allocator = allocator,
            .config = settings,
            .modules = module.Registry.init(allocator),
            .services = services.Registry.init(allocator),
            .lifecycle = lifecycle.Lifecycle.init(allocator),
        };
    }

    pub fn deinit(self: *Builder) void {
        if (self.state == .deinitialized) return;
        self.routes.deinit(self.allocator);
        self.middleware.deinit(self.allocator);
        self.modules.deinit();
        self.services.deinit();
        self.lifecycle.deinit() catch unreachable;
        self.state = .deinitialized;
    }

    fn ensureRegistration(self: *const Builder) !void {
        return switch (self.state) {
            .configuring, .building => {},
            .built => error.BuilderFrozen,
            .failed => error.BuilderFailed,
            .deinitialized => error.BuilderDeinitialized,
        };
    }

    fn ensureConfiguring(self: *const Builder) !void {
        if (self.state != .configuring) return switch (self.state) {
            .building => error.BuilderBuilding,
            .built => error.BuilderFrozen,
            .failed => error.BuilderFailed,
            .deinitialized => error.BuilderDeinitialized,
            .configuring => unreachable,
        };
    }

    pub fn addRoute(self: *Builder, route: app.Route) !void {
        try self.ensureRegistration();
        if (self.routes.items.len >= self.config.max_routes) return error.TooManyRoutes;
        try self.routes.append(self.allocator, route);
    }

    pub fn use(self: *Builder, middleware: app.Middleware) !void {
        try self.ensureRegistration();
        if (self.middleware.items.len >= self.config.max_middleware) return error.TooManyMiddleware;
        try self.middleware.append(self.allocator, middleware);
    }

    pub fn provide(self: *Builder, comptime T: type, value: *T) !void {
        try self.ensureRegistration();
        if (self.services.entries.items.len >= self.config.max_services) return error.TooManyServices;
        try self.services.provide(T, value);
    }

    pub fn resolve(self: *const Builder, comptime T: type) ?*T {
        return self.services.resolve(T);
    }

    pub fn addModule(self: *Builder, definition: module.Definition) !void {
        try self.ensureRegistration();
        if (self.modules.modules.items.len >= self.config.max_modules) return error.TooManyModules;
        try self.modules.add(definition);
    }

    pub fn addLifecycleHook(self: *Builder, hook: lifecycle.Hook) !void {
        try self.ensureRegistration();
        try self.lifecycle.add(hook);
    }

    pub fn build(self: *Builder) !Runtime {
        try self.ensureConfiguring();
        self.state = .building;
        errdefer {
            if (self.state == .building) self.state = .failed;
        }

        // Validate the complete graph before any module callback can mutate
        // the builder or allocate application resources.
        const order = try self.modules.validate(self.allocator);
        defer self.allocator.free(order);
        try self.modules.configureOrdered(order, @ptrCast(self));

        // Validate borrowed tables before transferring their backing storage.
        _ = try app.App.init(self.routes.items, self.middleware.items);
        self.services.freeze();
        try self.lifecycle.markReady();

        // Allocate every destination before moving an owned registry. If any
        // later allocation fails, the builder still owns all registries.
        const registered_services = try self.allocator.create(services.Registry);
        errdefer self.allocator.destroy(registered_services);

        // Transfer slices transactionally. The route slice is freed if the
        // middleware transfer fails; the builder's empty ArrayList is safe to
        // deinit on the failed path.
        const routes = try self.routes.toOwnedSlice(self.allocator);
        errdefer self.allocator.free(routes);
        // Keep the route cleanup armed until the middleware transfer has
        // completed. The error path must have exactly one owner for `routes`;
        // freeing it here as well as through `errdefer` would double-free when
        // ArrayList.toOwnedSlice reports an allocation failure.
        const middleware = try self.middleware.toOwnedSlice(self.allocator);
        errdefer self.allocator.free(middleware);
        const route_index = try self.allocator.create(routing.RouteIndex);
        errdefer self.allocator.destroy(route_index);
        route_index.* = try routing.RouteIndex.init(self.allocator, routes);
        const runtime_app = app.App.init(routes, middleware) catch unreachable;

        registered_services.* = self.services;
        self.services = services.Registry.init(self.allocator);
        const modules = self.modules;
        self.modules = module.Registry.init(self.allocator);
        const runtime_lifecycle = self.lifecycle;
        self.lifecycle = lifecycle.Lifecycle.init(self.allocator);
        self.state = .built;

        return .{
            .allocator = self.allocator,
            .app = runtime_app.withServices(registered_services).withIndex(route_index),
            .routes = routes,
            .middleware = middleware,
            .route_index = route_index,
            .modules = modules,
            .services = registered_services,
            .lifecycle = runtime_lifecycle,
            .config = self.config,
        };
    }
};

pub const Runtime = struct {
    allocator: std.mem.Allocator,
    app: app.App,
    routes: []const app.Route,
    middleware: []const app.Middleware,
    route_index: *routing.RouteIndex,
    modules: module.Registry,
    services: ?*services.Registry,
    lifecycle: lifecycle.Lifecycle,
    config: config.Config,
    deinitialized: bool = false,

    pub fn start(self: *Runtime) !void {
        if (self.deinitialized) return error.RuntimeDeinitialized;
        try self.lifecycle.start();
    }

    pub fn shutdown(self: *Runtime) !void {
        if (self.deinitialized) return error.RuntimeDeinitialized;
        try self.lifecycle.shutdown();
    }

    /// Runtime owns its tables and registry. It refuses to release them while
    /// lifecycle resources are active; callers must shutdown first. Repeated
    /// deinit on the same handle is harmless. Runtime values are move-only by
    /// convention because Zig has no language-level move semantics.
    pub fn deinit(self: *Runtime) !void {
        if (self.deinitialized) return;
        try self.lifecycle.deinit();
        if (self.services) |registry| {
            registry.deinit();
            self.allocator.destroy(registry);
            self.services = null;
        }
        self.route_index.deinit();
        self.allocator.destroy(self.route_index);
        self.modules.deinit();
        self.allocator.free(self.routes);
        self.allocator.free(self.middleware);
        self.routes = &.{};
        self.middleware = &.{};
        // App is a value that borrows the same tables. Clear its borrowed
        // views as part of the owner transition so a deinitialized Runtime
        // cannot expose freed route or middleware storage through `app`.
        self.app.routes = &.{};
        self.app.middleware = &.{};
        self.app.services = null;
        self.app.index = null;
        self.deinitialized = true;
    }
};

test "builder freezes routes, services and lifecycle into a runtime" {
    var value: u32 = 7;
    var builder = try Builder.init(std.testing.allocator, .{});
    defer builder.deinit();
    try builder.provide(u32, &value);
    const runtime = try builder.build();
    var owned = runtime;
    defer owned.deinit() catch unreachable;
    try std.testing.expectEqual(@as(?*u32, &value), owned.services.?.resolve(u32));
    try std.testing.expect(owned.app.index != null);
    try std.testing.expectError(error.BuilderFrozen, builder.addRoute(.{
        .method = .GET,
        .pattern = "/",
        .handler = undefined,
    }));
    try owned.deinit();
    try std.testing.expectEqual(@as(usize, 0), owned.app.routes.len);
    try std.testing.expectEqual(@as(usize, 0), owned.app.middleware.len);
    try std.testing.expect(owned.app.services == null);
    try owned.deinit();
}

test "runtime dispatch uses the compiled route index" {
    const handler = struct {
        fn run(ctx: *app.Context) !http.Response {
            return http.Response.text(ctx.param("id") orelse "static");
        }
    }.run;
    var builder = try Builder.init(std.testing.allocator, .{});
    defer builder.deinit();
    try builder.addRoute(.{ .method = .GET, .pattern = "/users/:id", .handler = handler });
    try builder.addRoute(.{ .method = .GET, .pattern = "/users/me", .handler = handler });
    var runtime = try builder.build();
    defer runtime.deinit() catch unreachable;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const response = runtime.app.handle(arena.allocator(), try http.Request.init(.GET, "/users/me", &.{}, ""));
    try std.testing.expectEqualStrings("static", response.body);
}

test "new subsystem entry points compile without changing runtime ownership" {
    _ = @import("../routing/routing.zig");
    _ = @import("../middleware/middleware.zig");
    _ = @import("../services/services.zig");
}

test "builder is failure-safe for every allocator failure" {
    const buildOnce = struct {
        fn run(allocator: std.mem.Allocator) !void {
            var value: u32 = 7;
            var builder = try Builder.init(allocator, .{});
            defer builder.deinit();
            try builder.provide(u32, &value);
            try builder.addRoute(.{ .method = .GET, .pattern = "/", .handler = undefined });
            try builder.use(struct {
                fn run(_: *app.Context, _: app.Next) !http.Response {
                    return http.Response.text("middleware");
                }
            }.run);
            var runtime = try builder.build();
            try runtime.shutdown();
            try runtime.deinit();
        }
    }.run;
    try std.testing.checkAllAllocationFailures(std.testing.allocator, buildOnce, .{});
}

test "module configuration failure leaves the builder failed and deinitializable" {
    const failing = struct {
        fn configure(_: *anyopaque) !void {
            return error.ModuleConfigurationFailed;
        }
    }.configure;
    var builder = try Builder.init(std.testing.allocator, .{});
    try builder.addModule(.{ .name = "broken", .configure = failing });
    try std.testing.expectError(error.ModuleConfigurationFailed, builder.build());
    try std.testing.expectEqual(State.failed, builder.state);
    try std.testing.expectError(error.BuilderFailed, builder.addRoute(.{
        .method = .GET,
        .pattern = "/",
        .handler = undefined,
    }));
    builder.deinit();
    builder.deinit();
}
