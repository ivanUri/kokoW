const std = @import("std");
const w = @import("kokow");
const settings_mod = @import("config/settings.zig");
const database_client = @import("infrastructure/database/client.zig");
const storage_client = @import("infrastructure/storage/kokob/client.zig");
const shops_repository = @import("modules/shops/repository.zig").Repository;
const ShopsService = @import("modules/shops/service.zig").Service;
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
const shops = @import("modules/shops/module.zig");
const products = @import("modules/products/module.zig");
const ProductsRepository = @import("modules/products/repository.zig").Repository;
const ProductsService = @import("modules/products/service.zig").Service;
const prices = @import("modules/prices/module.zig");
const PricesRepository = @import("modules/prices/repository.zig").Repository;
const PricesService = @import("modules/prices/service.zig").Service;

pub const App = struct {
    allocator: std.mem.Allocator,
    http: w.Application,
    services: *Services,

    pub fn deinit(self: *App) void {
        self.http.deinit();
        self.services.database.deinit();
        self.services.storage.deinit();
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
    storage: storage_client.Client,
    health_repository: HealthRepository,
    health_service: HealthService,
    greeting_service: GreetingService,
    items_repository: ItemsRepository,
    items_service: ItemsService,
    shops_repository: shops_repository,
    shops_service: ShopsService,
    products_repository: ProductsRepository,
    products_service: ProductsService,
    prices_repository: PricesRepository,
    prices_service: PricesService,
    guard: auth.Policy,
};

pub fn create(allocator: std.mem.Allocator, io: std.Io, settings: *const settings_mod.Settings) !App {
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
        .database = .{},
        .storage = .{ .allocator = allocator, .io = io },
        .health_repository = undefined,
        .health_service = undefined,
        .greeting_service = .{},
        .items_repository = undefined,
        .items_service = undefined,
        .shops_repository = undefined,
        .shops_service = undefined,
        .products_repository = undefined,
        .products_service = undefined,
        .prices_repository = undefined,
        .prices_service = undefined,
        .guard = .{},
    };
    try services.database.configure(allocator, .{ .url = settings.database_url });
    errdefer services.database.deinit();
    try services.storage.configure(allocator, io, settings.storage_path);
    errdefer services.storage.deinit();
    try services.storage.start();
    services.health_repository = .{ .client = &services.database };
    services.health_service = .{ .repository = &services.health_repository };
    services.items_repository = .{ .client = &services.database };
    services.items_service = .{ .repository = &services.items_repository };
    services.shops_repository = .{ .client = &services.storage };
    services.shops_service = .{ .repository = &services.shops_repository };
    services.products_repository = .{ .client = &services.storage };
    services.products_service = .{ .repository = &services.products_repository };
    services.prices_repository = .{ .client = &services.storage };
    services.prices_service = .{ .repository = &services.prices_repository };

    try http.use(request_id.handler);
    try http.get("/openapi.json", openapi.handle);
    try http.provide(database_client.Client, &services.database);
    try http.provide(storage_client.Client, &services.storage);
    try http.provide(logger_mod.Logger, &services.logger);
    try services.guard.install(&http, if (settings.bearer) |secret| secret.bytes else null);
    try services.database.install(&http, settings.seed_enabled, settings.auto_migrate);
    try health.register(&http, &services.health_service);
    try greeting.register(&http, &services.greeting_service);
    try items.register(&http, &services.items_service);
    try shops.register(&http, &services.shops_repository, &services.shops_service);
    try products.register(&http, &services.products_repository, &services.products_service);
    try prices.register(&http, &services.prices_repository, &services.prices_service);

    return .{ .allocator = allocator, .http = http, .services = services };
}
