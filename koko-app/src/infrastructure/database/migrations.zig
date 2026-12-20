const std = @import("std");
const w = @import("kokow");

pub const all = [_]w.database.Migration{
    .{
        .version = 1,
        .name = "create_app_metadata",
        .up_sql = @embedFile("metadata_migration"),
    },
    .{
        .version = 2,
        .name = "create_items",
        .up_sql = @embedFile("items_migration"),
    },
    .{
        .version = 3,
        .name = "create_item_audit",
        .up_sql = @embedFile("audit_migration"),
    },
    .{
        .version = 4,
        .name = "index_item_audit_retention",
        .up_sql = @embedFile("audit_retention_migration"),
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
