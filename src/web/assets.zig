//! Web-facing metadata that stays independent from the HTTP transport.
const std = @import("std");

pub const Asset = struct {
    path: []const u8,
    content_type: []const u8,

    pub fn validate(self: Asset) !void {
        if (self.path.len == 0 or self.path[0] != '/') return error.InvalidAssetPath;
        if (self.content_type.len == 0) return error.MissingContentType;
    }
};

test "web asset metadata has a stable boundary" {
    try (Asset{ .path = "/app.js", .content_type = "text/javascript" }).validate();
    try std.testing.expectError(error.InvalidAssetPath, (Asset{ .path = "app.js", .content_type = "text/javascript" }).validate());
}
