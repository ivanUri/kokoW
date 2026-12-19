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
    .{
        .version = 5,
        .name = "item_create_idempotency",
        .up_sql =
        \\CREATE TABLE kokow_item_create_keys (
        \\ owner_id TEXT NOT NULL CHECK (char_length(owner_id) BETWEEN 1 AND 64),
        \\ request_key TEXT NOT NULL CHECK (char_length(request_key) BETWEEN 1 AND 128),
        \\ request_name TEXT NOT NULL CHECK (char_length(request_name) BETWEEN 1 AND 200),
        \\ response_id BIGINT,
        \\ response_name TEXT,
        \\ response_created_at TEXT,
        \\ expires_at TIMESTAMPTZ NOT NULL DEFAULT (CURRENT_TIMESTAMP + INTERVAL '24 hours'),
        \\ PRIMARY KEY (owner_id, request_key),
        \\ CHECK ((response_id IS NULL AND response_name IS NULL AND response_created_at IS NULL)
        \\     OR (response_id IS NOT NULL AND response_name IS NOT NULL AND response_created_at IS NOT NULL))
        \\)
        ,
    },
    .{
        .version = 6,
        .name = "item_create_key_expiry_index",
        .up_sql = "CREATE INDEX kokow_item_create_keys_expiry_idx ON kokow_item_create_keys (expires_at)",
    },
};

test "migrations are ordered" {
    for (all, 1..) |migration, version| try std.testing.expectEqual(@as(u64, version), migration.version);
}
