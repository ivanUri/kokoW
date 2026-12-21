const std = @import("std");
const app_module = @import("app.zig");
const settings = @import("config/settings.zig");
const audit = @import("infrastructure/storage/kokob/audit.zig");
const StorageClient = @import("infrastructure/storage/kokob/client.zig").Client;

pub fn main(init: std.process.Init) !void {
    var configuration = try settings.Settings.load(init);
    defer configuration.deinit();
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len > 1 and std.mem.eql(u8, args[1], "audit-prune")) {
        if (args.len != 3) return error.ExpectedRetentionDays;
        const days = try audit.retentionDays(args[2]);
        var client: StorageClient = .{ .allocator = init.gpa, .io = init.io };
        defer client.deinit();
        try client.configure(init.gpa, init.io, configuration.storage_path);
        try client.start();
        const deleted = try audit.prune(&client, days);
        std.debug.print("koko-app audit retention records removed: {d} (inspection only)\n", .{deleted});
        return;
    }
    var app = try app_module.create(init.gpa, init.io, &configuration);
    defer app.deinit();
    try app.run(init);
}

test {
    _ = @import("tests/routes.zig");
    _ = @import("tests/integration.zig");
    _ = @import("infrastructure/storage/kokob/audit.zig");
    _ = @import("modules/items/dto.zig");
    _ = @import("infrastructure/storage/kokob/repository.zig");
    _ = @import("infrastructure/sources/shopee/url.zig");
    _ = @import("infrastructure/sources/shopee/source.zig");
    _ = @import("modules/products/repository.zig");
    _ = @import("modules/prices/repository.zig");
}
