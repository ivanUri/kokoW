//! `Set-Cookie` formatting with safe defaults.
const std = @import("std");
const headers = @import("headers.zig");

pub const SameSite = enum { strict, lax, none };

pub const Cookie = struct {
    name: []const u8,
    value: []const u8,
    /// `null` makes a session cookie; `0` removes the cookie.
    max_age: ?u32 = null,
    path: []const u8 = "/",
    domain: ?[]const u8 = null,
    http_only: bool = true,
    secure: bool = true,
    same_site: SameSite = .lax,

    /// The caller owns the returned header value.
    pub fn serialize(self: Cookie, allocator: std.mem.Allocator) ![]u8 {
        if (!headers.isToken(self.name)) return error.InvalidCookie;
        // RFC 6265 cookie-octet: no controls, spaces, quotes, commas,
        // semicolons or backslashes, so a value cannot add attributes.
        for (self.value) |byte| if (byte <= 32 or byte >= 127 or byte == '"' or byte == ',' or byte == ';' or byte == '\\')
            return error.InvalidCookie;
        for ([_][]const u8{ self.path, self.domain orelse "" }) |attribute| {
            for (attribute) |byte| if (byte < 32 or byte >= 127 or byte == ';') return error.InvalidCookie;
        }
        if (self.same_site == .none and !self.secure) return error.InsecureSameSiteNone;

        var out: std.Io.Writer.Allocating = .init(allocator);
        errdefer out.deinit();
        const writer = &out.writer;
        try writer.print("{s}={s}; Path={s}", .{ self.name, self.value, self.path });
        if (self.domain) |domain| try writer.print("; Domain={s}", .{domain});
        if (self.max_age) |seconds| try writer.print("; Max-Age={d}", .{seconds});
        if (self.http_only) try writer.writeAll("; HttpOnly");
        if (self.secure) try writer.writeAll("; Secure");
        try writer.writeAll(switch (self.same_site) {
            .strict => "; SameSite=Strict",
            .lax => "; SameSite=Lax",
            .none => "; SameSite=None",
        });
        return out.toOwnedSlice();
    }
};

test "cookie serialization is safe by default and rejects injection" {
    const text = try (Cookie{ .name = "sid", .value = "abc", .max_age = 60 }).serialize(std.testing.allocator);
    defer std.testing.allocator.free(text);
    try std.testing.expectEqualStrings("sid=abc; Path=/; Max-Age=60; HttpOnly; Secure; SameSite=Lax", text);
    try std.testing.expectError(error.InvalidCookie, (Cookie{ .name = "sid", .value = "a; Domain=evil" }).serialize(std.testing.allocator));
    try std.testing.expectError(error.InvalidCookie, (Cookie{ .name = "a b", .value = "" }).serialize(std.testing.allocator));
    try std.testing.expectError(error.InsecureSameSiteNone, (Cookie{ .name = "a", .value = "", .secure = false, .same_site = .none }).serialize(std.testing.allocator));
}
