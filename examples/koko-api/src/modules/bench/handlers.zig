const std = @import("std");
const builtin = @import("builtin");
const w = @import("kokow");
const errors = @import("../../http/errors.zig");

const max_cpu_rounds = 1_000_000;
const max_bulk_items = 1_000;

const BulkItem = struct {
    id: u32,
    value: []const u8,
};

pub fn plain(_: *w.Context) !w.Response {
    return w.Response.text("koko-api zig-native\n");
}

pub fn json(ctx: *w.Context) !w.Response {
    return w.Response.json(ctx.allocator, .{
        .service = "koko-api",
        .runtime = "kokoW",
        .language = "zig",
        .ok = true,
    });
}

pub fn info(ctx: *w.Context) !w.Response {
    return w.Response.json(ctx.allocator, .{
        .build_mode = @tagName(builtin.mode),
        .os = @tagName(builtin.os.tag),
        .arch = @tagName(builtin.cpu.arch),
        .workers = 8,
        .database_pool = 8,
    });
}

pub fn cpu(ctx: *w.Context) !w.Response {
    const rounds = std.fmt.parseInt(u32, ctx.param("rounds") orelse "", 10) catch
        return errors.text(.bad_request, "rounds must be an integer");
    if (rounds == 0 or rounds > max_cpu_rounds)
        return errors.text(.bad_request, "rounds must be between 1 and 1000000");

    var state: u64 = 0xcbf29ce484222325;
    for (0..rounds) |index| {
        if (index & 4095 == 0) try ctx.check();
        state ^= @as(u64, @intCast(index)) + 0x9e3779b97f4a7c15;
        state *%= 0x100000001b3;
        state ^= state >> 32;
    }
    return w.Response.json(ctx.allocator, .{ .rounds = rounds, .digest = state });
}

pub fn bulk(ctx: *w.Context) !w.Response {
    const count = std.fmt.parseInt(u32, ctx.param("count") orelse "", 10) catch
        return errors.text(.bad_request, "count must be an integer");
    if (count == 0 or count > max_bulk_items)
        return errors.text(.bad_request, "count must be between 1 and 1000");

    var items: std.ArrayList(BulkItem) = .empty;
    defer items.deinit(ctx.allocator);
    try items.ensureTotalCapacity(ctx.allocator, count);
    for (0..count) |index| {
        try items.append(ctx.allocator, .{ .id = @intCast(index), .value = "zig" });
    }
    return w.Response.json(ctx.allocator, items.items);
}

pub fn database(ctx: *w.Context) !w.Response {
    const database_service = ctx.service(w.database.Database) orelse
        return errors.text(.service_unavailable, "database unavailable");
    var result = database_service.queryWithOptions(.{ .timeout_ms = 1000, .io = ctx.io }, ctx.allocator, .{ .sql = "SELECT 1" }) catch
        return errors.text(.service_unavailable, "database query failed");
    defer result.deinit();
    return w.Response.json(ctx.allocator, .{ .database = "postgres", .ok = true });
}
