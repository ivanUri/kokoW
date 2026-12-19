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
    .{
        .version = 3,
        .name = "item_owner",
        .up_sql = "ALTER TABLE kokow_items ADD COLUMN owner_id TEXT CHECK (char_length(owner_id) BETWEEN 1 AND 64)",
    },
    .{
        .version = 4,
        .name = "items_owner_id_index",
        .up_sql = "CREATE INDEX kokow_items_owner_id_idx ON kokow_items (owner_id, id DESC)",
    },
};

test "migrations are ordered" {
    for (all, 1..) |migration, version| try std.testing.expectEqual(@as(u64, version), migration.version);
}
