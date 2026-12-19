const std = @import("std");
const w = @import("kokow");

pub const all = [_]w.database.Migration{
    .{
        .version = 1,
        .name = "create_app_metadata",
        .up_sql = "CREATE TABLE IF NOT EXISTS kokow_app_metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL, updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW())",
    },
};

test "migrations are ordered and non-empty" {
    var previous: u64 = 0;
    for (all) |migration| {
        try std.testing.expect(migration.version > previous);
        try std.testing.expect(migration.up_sql.len != 0);
        previous = migration.version;
    }
}
