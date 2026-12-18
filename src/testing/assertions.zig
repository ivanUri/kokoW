//! Small framework test contracts; production modules do not depend on them.
const std = @import("std");

pub fn expectEqualBytes(expected: []const u8, actual: []const u8) !void {
    try std.testing.expectEqualStrings(expected, actual);
}

test "testing assertions keep test-only helpers isolated" {
    try expectEqualBytes("ok", "ok");
}
