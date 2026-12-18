//! Contract metadata owned by KokoW's adapter boundary.
//!
//! Koko IDL remains the source of generated types and compiler semantics.
//! This module only validates the metadata KokoW needs to bind a generated
//! operation to an application handler; it does not own an HTTP server.
const std = @import("std");

pub const Operation = struct {
    name: []const u8,
    method: []const u8,
    path: []const u8,

    pub fn validate(self: Operation) !void {
        if (!isToken(self.name)) return error.InvalidOperationName;
        if (!isToken(self.method)) return error.InvalidMethod;
        if (self.path.len == 0 or self.path[0] != '/') return error.InvalidPath;
    }
};

pub fn isToken(value: []const u8) bool {
    if (value.len == 0) return false;
    for (value) |c| switch (c) {
        'a'...'z', 'A'...'Z', '0'...'9', '_', '-', '.', ':' => {},
        else => return false,
    };
    return true;
}

test "IDL adapter validates generated operation metadata" {
    try (Operation{ .name = "Echo", .method = "GET", .path = "/echo" }).validate();
    try std.testing.expectError(error.InvalidOperationName, (Operation{ .name = "", .method = "GET", .path = "/echo" }).validate());
    try std.testing.expectError(error.InvalidPath, (Operation{ .name = "Echo", .method = "GET", .path = "echo" }).validate());
}
