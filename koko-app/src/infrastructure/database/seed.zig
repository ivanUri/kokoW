const std = @import("std");
const w = @import("kokow");

/// Deterministic development seed statements. The database adapter will
/// execute these only from an explicit seed command; startup never mutates
/// production data implicitly.
pub const statements = [_][]const u8{
    @embedFile("metadata_seed"),
};

pub fn apply(database: *w.database.Database) !void {
    for (statements) |statement| _ = try database.execute(.{ .sql = statement });
}

pub fn validate() !void {
    for (statements) |statement| if (statement.len == 0) return error.EmptySeedStatement;
}

test "seed statements are explicit and non-empty" {
    try validate();
    try std.testing.expect(statements.len != 0);
}
