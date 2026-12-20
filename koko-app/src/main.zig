const std = @import("std");
const app_module = @import("app.zig");
const settings = @import("config/settings.zig");
const audit = @import("infrastructure/database/audit.zig");
const Client = @import("infrastructure/database/client.zig").Client;

pub fn main(init: std.process.Init) !void {
    var configuration = try settings.Settings.load(init);
    defer configuration.deinit();
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len > 1 and std.mem.eql(u8, args[1], "audit-prune")) {
        if (args.len != 3) return error.ExpectedRetentionDays;
        const days = try audit.retentionDays(args[2]);
        var client: Client = .{};
        defer client.deinit();
        try client.configure(init.gpa, .{ .url = configuration.database_url });
        const database = if (client.database) |*db| db else return error.DatabaseUnavailable;
        try database.start();
        defer database.stop() catch {};
        const deleted = try audit.prune(database, days);
        std.debug.print("koko-app audit rows removed: {d}\n", .{deleted});
        return;
    }
    if (configuration.migration_only) {
        var client: Client = .{};
        defer client.deinit();
        try client.configure(init.gpa, .{ .url = configuration.database_url });
        const applied = try client.migrate();
        std.debug.print("koko-app migrations applied: {d}\n", .{applied});
        return;
    }
    var app = try app_module.create(init.gpa, init.io, &configuration);
    defer app.deinit();
    try app.run(init);
}

test {
    _ = @import("tests/routes.zig");
    _ = @import("tests/integration.zig");
    _ = @import("infrastructure/database/migrations.zig");
    _ = @import("infrastructure/database/seed.zig");
    _ = @import("modules/items/dto.zig");
    _ = @import("infrastructure/storage/kokob/repository.zig");
    _ = @import("infrastructure/sources/shopee/url.zig");
    _ = @import("infrastructure/sources/shopee/source.zig");
    _ = @import("modules/products/repository.zig");
    _ = @import("modules/prices/repository.zig");
}
