const std = @import("std");
const w = @import("kokow");
const bench = @import("modules/bench/module.zig");
const items = @import("modules/items/module.zig");

pub fn build(allocator: std.mem.Allocator, database: *w.database.Database, development: bool) !w.Runtime {
    var builder = try w.ApplicationBuilder.init(allocator, .{
        .max_body_bytes = 4096,
        .max_workers = 8,
        .queue_capacity = 256,
        .read_timeout_ms = 10000,
        .write_timeout_ms = 10000,
        .shutdown_timeout_ms = 15000,
    });
    errdefer builder.deinit();
    try database.install(&builder);
    if (development) try bench.register(&builder);
    try items.register(&builder);
    const runtime = try builder.build();
    builder.deinit();
    return runtime;
}
