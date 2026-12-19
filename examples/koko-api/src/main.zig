const std = @import("std");
const w = @import("kokow");
const postgres = @import("postgres");
const app = @import("app.zig");
const config = @import("config.zig");
const options = @import("api_build_options");
const migrations = @import("database/migrations.zig");
const identities = @import("security/identities.zig");
const writes = @import("security/write_policy.zig");

pub fn main(init: std.process.Init) !void {
    var environment = try w.env.Environment.loadProcess(init.gpa, init.minimal.environ);
    defer environment.deinit();
    // Production flag must come from the process, not a dotenv file.
    const production = std.mem.eql(u8, environment.get("KOKOW_ENV") orelse "", "production");
    if (!production) {
        var local = try w.env.Environment.loadDefault(init.gpa, init.io, init.minimal.environ);
        std.mem.swap(w.env.Environment, &environment, &local);
        local.deinit();
    }
    const migration_mode = try config.migrationMode(production, environment.get("KOKOW_MIGRATE_ONLY"), environment.get("KOKOW_AUTO_MIGRATE"));
    var settings = try config.Config.load(init, &environment);
    defer settings.deinit();

    const address = try std.Io.net.IpAddress.parse(settings.host, settings.port);
    const api_docs = try config.apiDocsEnabled(options.with_api_docs, production, environment.get("KOKOW_API_DOCS"), address);
    var postgres_client = try postgres.Postgres.initWithOptions(init.gpa, settings.conninfo, .{ .connect_timeout_seconds = 5, .statement_timeout_ms = 5000, .lock_timeout_ms = 2000 });
    defer postgres_client.deinit();
    var database = try w.database.Database.init(init.gpa, postgres_client.driver(), 1, 8);
    defer database.deinit() catch unreachable;
    var entries: [identities.capacity]w.security.credentials.Entry = undefined;
    var identities_store = try w.security.credentials.Store.init(&entries);
    if (migration_mode != .migrate_only) try identities.load(&identities_store, &environment, init.io, init.gpa, production);
    var policy: w.security.credentials.Policy = .{
        .store = &identities_store,
        .now_ms = identities.wallNow,
        .kind = .bearer,
    };
    var buckets: [identities.capacity]w.security.rate_limit.Entry = undefined;
    var limiter = try w.security.rate_limit.Limiter.init(&buckets, std.time.ms_per_min, try writes.limit(environment.get("KOKOW_WRITE_RATE_LIMIT")));
    var write_policy: w.security.rate_limit.Policy = .{ .limiter = &limiter, .key = writes.owner, .now_ms = writes.now };
    var health = w.runtime.health.State{};
    var runtime = try app.build(init.gpa, &database, &policy, &write_policy, &health, !production, api_docs);
    defer runtime.deinit() catch unreachable;

    try runtime.start();
    defer runtime.shutdown() catch {};
    if (migration_mode != .serve) _ = try database.migrate(&migrations.all);
    if (migration_mode == .migrate_only) return;

    std.log.info("koko-api listening on http://{s}:{d}", .{ settings.host, settings.port });
    var controller = w.server.ShutdownController.init(init.io);
    var bridge = try w.runtime.signals.ProcessSignals.install(&controller);
    defer bridge.deinit();
    var server_options = w.server.Options.fromConfig(runtime.config);
    server_options.health = &health;
    try w.server.serveWithShutdown(init.io, init.gpa, address, runtime.app, server_options, &controller);
}

test {
    _ = config;
    _ = identities;
    _ = writes;
    _ = migrations;
    _ = postgres;
    _ = @import("modules/items/model.zig");
    _ = @import("modules/items/handlers.zig");
}
