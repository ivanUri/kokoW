//! Application builder and immutable runtime owner.
const std = @import("std");
const app = @import("../app.zig");
const config = @import("config.zig");
const lifecycle = @import("lifecycle.zig");
const module = @import("module.zig");
const services = @import("services.zig");

pub const Builder = struct {
    allocator: std.mem.Allocator,
    config: config.Config,
    routes: std.ArrayList(app.Route) = .empty,
    middleware: std.ArrayList(app.Middleware) = .empty,
    modules: module.Registry,
    services: services.Registry,
    lifecycle: lifecycle.Lifecycle,
    built: bool = false,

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
        self.routes.deinit(self.allocator);
        self.middleware.deinit(self.allocator);
        self.modules.deinit();
        self.services.deinit();
        self.lifecycle.deinit();
        self.* = undefined;
    }

    pub fn addRoute(self: *Builder, route: app.Route) !void {
        if (self.built) return error.BuilderFrozen;
        if (self.routes.items.len >= self.config.max_routes) return error.TooManyRoutes;
        try self.routes.append(self.allocator, route);
    }

    pub fn use(self: *Builder, middleware: app.Middleware) !void {
        if (self.built) return error.BuilderFrozen;
        if (self.middleware.items.len >= self.config.max_middleware) return error.TooManyMiddleware;
        try self.middleware.append(self.allocator, middleware);
    }

    pub fn provide(self: *Builder, comptime T: type, value: *T) !void {
        if (self.built) return error.BuilderFrozen;
        if (self.services.entries.items.len >= self.config.max_services) return error.TooManyServices;
        try self.services.provide(T, value);
    }

    pub fn resolve(self: *const Builder, comptime T: type) ?*T {
        return self.services.resolve(T);
    }

    pub fn addModule(self: *Builder, definition: module.Definition) !void {
        if (self.built) return error.BuilderFrozen;
        if (self.modules.modules.items.len >= self.config.max_modules) return error.TooManyModules;
        try self.modules.add(definition);
    }

    pub fn addLifecycleHook(self: *Builder, hook: lifecycle.Hook) !void {
        if (self.built) return error.BuilderFrozen;
        try self.lifecycle.add(hook);
    }

    pub fn build(self: *Builder) !Runtime {
        if (self.built) return error.BuilderFrozen;
        try self.modules.configure(@ptrCast(self));
        self.services.freeze();
        try self.lifecycle.markReady();

        const routes = try self.routes.toOwnedSlice(self.allocator);
        const middleware = try self.middleware.toOwnedSlice(self.allocator);
        errdefer {
            self.allocator.free(routes);
            self.allocator.free(middleware);
        }
        const runtime_app = try app.App.init(routes, middleware);
        self.built = true;

        const modules = self.modules;
        self.modules = module.Registry.init(self.allocator);
        const registered_services = try self.allocator.create(services.Registry);
        registered_services.* = self.services;
        self.services = services.Registry.init(self.allocator);
        const runtime_lifecycle = self.lifecycle;
        self.lifecycle = lifecycle.Lifecycle.init(self.allocator);

        return .{
            .allocator = self.allocator,
            .app = runtime_app.withServices(registered_services),
            .routes = routes,
            .middleware = middleware,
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
    modules: module.Registry,
    services: *services.Registry,
    lifecycle: lifecycle.Lifecycle,
    config: config.Config,

    pub fn start(self: *Runtime) !void {
        try self.lifecycle.start();
    }

    pub fn shutdown(self: *Runtime) !void {
        try self.lifecycle.shutdown();
    }

    pub fn deinit(self: *Runtime) void {
        self.lifecycle.deinit();
        self.services.deinit();
        self.allocator.destroy(self.services);
        self.modules.deinit();
        self.allocator.free(self.routes);
        self.allocator.free(self.middleware);
        self.* = undefined;
    }
};

test "builder freezes routes, services and lifecycle into a runtime" {
    var value: u32 = 7;
    var builder = try Builder.init(std.testing.allocator, .{});
    defer builder.deinit();
    try builder.provide(u32, &value);
    const runtime = try builder.build();
    var owned = runtime;
    defer owned.deinit();
    try std.testing.expectEqual(@as(?*u32, &value), owned.services.resolve(u32));
    try std.testing.expectError(error.BuilderFrozen, builder.addRoute(.{
        .method = .GET,
        .pattern = "/",
        .handler = undefined,
    }));
}
