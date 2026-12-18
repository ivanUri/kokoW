const std = @import("std");
const w = @import("kokow");

pub const Item = struct {
    id: i64,
    name: []const u8,
    created_at: []const u8,
};

pub fn fromRow(row: []const w.database.Value) ?Item {
    return .{
        .id = parseId(row, 0) orelse return null,
        .name = textValue(row, 1) orelse return null,
        .created_at = textValue(row, 2) orelse return null,
    };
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
        .unsigned => |value| @intCast(value),
        .text => |value| std.fmt.parseInt(i64, value, 10) catch null,
        else => null,
    };
}
