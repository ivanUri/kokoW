const std = @import("std");
const w = @import("kokow");
const contract = @import("contract");

pub const Item = contract.Item;

/// Copy out of the database result arena into the request arena before
/// releasing the result. The generated adapter serializes the returned value.
pub fn fromRow(allocator: std.mem.Allocator, row: []const w.database.Value) !Item {
    const id = parseId(row, 0) orelse return error.InvalidDatabaseRow;
    // The JSON SDK uses JavaScript numbers; fail rather than round a BIGINT.
    if (id <= 0 or id > 9007199254740991) return error.InvalidDatabaseRow;
    const name = textValue(row, 1) orelse return error.InvalidDatabaseRow;
    const created_at = textValue(row, 2) orelse return error.InvalidDatabaseRow;
    const name_owned = try allocator.dupe(u8, name);
    errdefer allocator.free(name_owned);
    const created_owned = try allocator.dupe(u8, created_at);
    return .{ .id = id, .name = name_owned, .created_at = created_owned };
}

fn textValue(row: []const w.database.Value, index: usize) ?[]const u8 {
    if (index >= row.len) return null;
    return switch (row[index]) {
        .text => |value| value,
        else => null,
    };
}

fn parseId(row: []const w.database.Value, index: usize) ?i64 {
    if (index >= row.len) return null;
    return switch (row[index]) {
        .integer => |value| value,
        .unsigned => |value| std.math.cast(i64, value),
        .text => |value| std.fmt.parseInt(i64, value, 10) catch null,
        else => null,
    };
}

test "item conversion copies borrowed row text and rejects unsafe integers" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var name = [_]u8{ 'o', 'k' };
    const item = try fromRow(arena.allocator(), &.{ .{ .integer = 1 }, .{ .text = &name }, .{ .text = "date" } });
    name[0] = 'x';
    try std.testing.expectEqualStrings("ok", item.name);
    try std.testing.expectError(error.InvalidDatabaseRow, fromRow(arena.allocator(), &.{ .{ .unsigned = std.math.maxInt(u64) }, .{ .text = "x" }, .{ .text = "date" } }));
}
