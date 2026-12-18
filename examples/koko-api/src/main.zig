const std = @import("std");
const w = @import("kokow");
const postgres = @import("postgres");
const app = @import("app.zig");
const config = @import("config.zig");
const migrations = @import("database/migrations.zig");

pub fn main(init: std.process.Init) !void {
    var environment = try w.env.Environment.loadDefault(init.gpa, init.io, init.minimal.environ);
    defer environment.deinit();
    var settings = try config.Config.load(init, &environment);
    defer settings.deinit();

    var postgres_client = try postgres.Postgres.init(init.gpa, settings.conninfo);
    defer postgres_client.deinit();
    var database = try w.database.Database.init(init.gpa, postgres_client.driver(), 1, 8);
    defer database.deinit() catch unreachable;
    var runtime = try app.build(init.gpa, &database);
    defer runtime.deinit() catch unreachable;

    try runtime.start();
    defer runtime.shutdown() catch {};
    _ = try database.migrate(&migrations.all);

    const address = try std.Io.net.IpAddress.parse(settings.host, settings.port);
    std.log.info("koko-api listening on http://{s}:{d}", .{ settings.host, settings.port });
    try w.server.serve(init.io, init.gpa, address, runtime.app, w.server.Options.fromConfig(runtime.config));
}
