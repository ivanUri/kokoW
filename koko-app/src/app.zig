const std = @import("std");
const w = @import("kokow");
const settings_mod = @import("config/settings.zig");
const database_client = @import("infrastructure/database/client.zig");
const database_lifecycle = @import("infrastructure/database/lifecycle.zig");
const logger_mod = @import("infrastructure/logging/logger.zig");
const auth = @import("infrastructure/auth/guard.zig");
const request_id = @import("middleware/request_id.zig");
const openapi = @import("routes/openapi.zig");
const health = @import("modules/health/module.zig");
const HealthService = @import("modules/health/service.zig").Service;
const HealthRepository = @import("modules/health/repository.zig").Repository;
const greeting = @import("modules/greeting/module.zig");
const GreetingService = @import("modules/greeting/service.zig").Service;
const items = @import("modules/items/module.zig");
const ItemsService = @import("modules/items/service.zig").Service;
const ItemsRepository = @import("modules/items/repository.zig").Repository;

pub const App = struct {
    allocator: std.mem.Allocator,
    http: w.Application,
    services: *Services,

    pub fn deinit(self: *App) void {
        self.http.deinit();
        self.allocator.destroy(self.services);
        self.* = undefined;
    }

    pub fn build(self: *App) !w.Runtime {
        return self.http.build();
    }

    pub fn run(self: *App, init: std.process.Init) !void {
        return self.http.runWithSignals(init);
    }
};

const Services = struct {
    logger: logger_mod.Logger,
    database: database_client.Client,
    database_lifecycle: database_lifecycle.Lifecycle,
    health_repository: HealthRepository,
    health_service: HealthService,
    greeting_service: GreetingService,
    items_repository: ItemsRepository,
    items_service: ItemsService,
    guard: w.security.auth.Guard,
};

pub fn create(allocator: std.mem.Allocator, settings: *const settings_mod.Settings) !App {
    var http = try w.Application.initWithOptions(allocator, .{
        .host = settings.host,
        .port = settings.port,
        .config = .{
            .max_body_bytes = 1024 * 1024,
            .max_workers = 8,
            .queue_capacity = 256,
            .read_timeout_ms = 10000,
            .write_timeout_ms = 10000,
            .shutdown_timeout_ms = 15000,
        },
    });
    errdefer http.deinit();

    const services = try allocator.create(Services);
    errdefer allocator.destroy(services);
    services.* = .{
        .logger = .{},
        .database = try database_client.Client.init(.{ .url = settings.database_url }),
        .database_lifecycle = undefined,
        .health_repository = undefined,
        .health_service = undefined,
        .greeting_service = .{},
        .items_repository = undefined,
        .items_service = undefined,
        .guard = .{ .authenticate = auth.authenticate },
    };
    services.database_lifecycle = .{ .client = &services.database };
    services.health_repository = .{ .client = &services.database };
    services.health_service = .{ .repository = &services.health_repository };
    services.items_repository = .{ .client = &services.database };
    services.items_service = .{ .repository = &services.items_repository };

    try http.use(request_id.handler);
    try http.get("/openapi.json", openapi.handle);
    try http.provide(database_client.Client, &services.database);
    try http.provide(logger_mod.Logger, &services.logger);
    try auth.install(&http, &services.guard);
    try http.addLifecycleHook(services.database_lifecycle.hook());
    try health.register(&http, &services.health_service);
    try greeting.register(&http, &services.greeting_service);
    try items.register(&http, &services.items_service);

    // Auth is registered and ready for protected modules; no business route
    // is protected until its authorization policy is defined in a later phase.
    _ = auth.middleware;
    return .{ .allocator = allocator, .http = http, .services = services };
}
