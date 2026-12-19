const std = @import("std");

/// Deterministic development seed statements. The database adapter will
/// execute these only from an explicit seed command; startup never mutates
/// production data implicitly.
pub const statements = [_][]const u8{
    "INSERT INTO kokow_app_metadata (key, value) VALUES ('schema_owner', 'koko-app') ON CONFLICT (key) DO NOTHING",
};

pub fn validate() !void {
    for (statements) |statement| if (statement.len == 0) return error.EmptySeedStatement;
}

test "seed statements are explicit and non-empty" {
    try validate();
    try std.testing.expect(statements.len != 0);
}
