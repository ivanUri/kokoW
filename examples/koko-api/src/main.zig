const std = @import("std");
const w = @import("kokow");
const postgres = @import("postgres");
const app = @import("app.zig");
const config = @import("config.zig");
const migrations = @import("database/migrations.zig");

pub fn main(init: std.process.Init) !void {
    var environment = try w.env.Environment.loadProcess(init.gpa, init.minimal.environ);
    defer environment.deinit();
    // Production flag must come from the process, not a dotenv file.
    if (!std.mem.eql(u8, environment.get("KOKOW_ENV") orelse "", "production")) {
        var local = try w.env.Environment.loadDefault(init.gpa, init.io, init.minimal.environ);
        std.mem.swap(w.env.Environment, &environment, &local);
        local.deinit();
    }
    var settings = try config.Config.load(init, &environment);
    defer settings.deinit();

    var postgres_client = try postgres.Postgres.initWithOptions(init.gpa, settings.conninfo, .{ .connect_timeout_seconds = 5, .statement_timeout_ms = 5000, .lock_timeout_ms = 2000 });
    defer postgres_client.deinit();
    var database = try w.database.Database.init(init.gpa, postgres_client.driver(), 1, 8);
    defer database.deinit() catch unreachable;
    var runtime = try app.build(init.gpa, &database);
    defer runtime.deinit() catch unreachable;

    try runtime.start();
    defer runtime.shutdown() catch {};
    const migrate_only = std.mem.eql(u8, environment.get("KOKOW_MIGRATE_ONLY") orelse "0", "1");
    const auto_migrate = environment.get("KOKOW_AUTO_MIGRATE") orelse "1";
    if (!std.mem.eql(u8, auto_migrate, "0") and !std.mem.eql(u8, auto_migrate, "1")) return error.InvalidMigrationMode;
    if (migrate_only or std.mem.eql(u8, auto_migrate, "1")) _ = try database.migrate(&migrations.all);
    if (migrate_only) return;

    const address = try std.Io.net.IpAddress.parse(settings.host, settings.port);
    std.log.info("koko-api listening on http://{s}:{d}", .{ settings.host, settings.port });
    var controller = w.server.ShutdownController.init(init.io);
    var bridge = try w.runtime.signals.ProcessSignals.install(&controller);
    defer bridge.deinit();
    try w.server.serveWithShutdown(init.io, init.gpa, address, runtime.app, w.server.Options.fromConfig(runtime.config), &controller);
}

test {
    _ = config;
    _ = migrations;
    _ = postgres;
    _ = @import("modules/items/model.zig");
    _ = @import("modules/items/handlers.zig");
}
