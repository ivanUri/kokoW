const std = @import("std");
const w = @import("kokow");

pub const all = [_]w.database.Migration{
    .{
        .version = 1,
        .name = "create_items",
        .up_sql = "CREATE TABLE IF NOT EXISTS kokow_items (id BIGSERIAL PRIMARY KEY, name TEXT NOT NULL CHECK (char_length(name) BETWEEN 1 AND 200), created_at TIMESTAMPTZ NOT NULL DEFAULT NOW())",
    },
    .{
        .version = 2,
        .name = "items_name_index",
        .up_sql = "CREATE INDEX IF NOT EXISTS kokow_items_name_idx ON kokow_items (name)",
    },
};

test "migrations are ordered" {
    try std.testing.expectEqual(@as(u64, 1), all[0].version);
    try std.testing.expectEqual(@as(u64, 2), all[1].version);
}
