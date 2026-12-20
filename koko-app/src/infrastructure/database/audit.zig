const std = @import("std");
const w = @import("kokow");

pub fn retentionDays(raw: []const u8) !u16 {
    if (raw.len == 0 or raw.len > 4) return error.InvalidRetentionDays;
    for (raw) |byte| if (!std.ascii.isDigit(byte)) return error.InvalidRetentionDays;
    const days = std.fmt.parseInt(u16, raw, 10) catch return error.InvalidRetentionDays;
    if (days < 1 or days > 3650) return error.InvalidRetentionDays;
    return days;
}

/// One bounded maintenance batch. The operator chooses the retention window
/// and runs the command with their database maintenance credentials.
pub fn prune(database: *w.database.Database, days: u16) !u64 {
    const result = try database.execute(.{
        .sql = "DELETE FROM koko_app_item_audit WHERE id IN (" ++
            "SELECT id FROM koko_app_item_audit WHERE occurred_at < NOW() - ($1::int * INTERVAL '1 day') " ++
            "ORDER BY occurred_at, id LIMIT 1000 FOR UPDATE SKIP LOCKED)",
        .params = &.{.{ .integer = days }},
    });
    return result.affected_rows;
}
