//! HTTP header primitives and validation shared by request/response values.
const std = @import("std");

/// These aliases intentionally keep the stdlib as the protocol source of truth.
/// Header names and values are borrowed; callers retain ownership of their bytes.
pub const Method = std.http.Method;
pub const Status = std.http.Status;
pub const Header = std.http.Header;

/// Maximum accepted origin-form target size, excluding any transport framing.
pub const max_target_bytes = 4096;

/// Validate an HTTP token according to RFC 9110's tchar set.
pub fn isToken(bytes: []const u8) bool {
    if (bytes.len == 0) return false;
    for (bytes) |c| switch (c) {
        'a'...'z', 'A'...'Z', '0'...'9', '!', '#', '$', '%', '&', '\'', '*', '+', '-', '.', '^', '_', '`', '|', '~' => {},
        else => return false,
    };
    return true;
}

/// Validate a field value before it is written to a wire response.
pub fn isHeaderValue(bytes: []const u8) bool {
    for (bytes) |c| {
        if ((c < 32 and c != '\t') or c == 127) return false;
    }
    return true;
}

test "header token and value checks" {
    try std.testing.expect(isToken("x-request-id"));
    try std.testing.expect(!isToken("Content Type"));
    try std.testing.expect(!isHeaderValue("value\r\nX-Evil: 1"));
}
