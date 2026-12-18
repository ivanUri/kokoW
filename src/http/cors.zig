//! Explicit CORS policy metadata. Response decoration is performed by App so
//! preflight requests and normal responses use one policy boundary.
const std = @import("std");
const request = @import("request.zig");

pub const Policy = struct {
    allow_origin: []const u8 = "*",
    allow_methods: []const u8 = "GET, HEAD, POST, PUT, PATCH, DELETE, OPTIONS",
    allow_headers: []const u8 = "",
    allow_credentials: bool = false,
    max_age_seconds: ?u32 = null,

    pub fn validate(self: Policy) !void {
        if (self.allow_origin.len == 0 or !isHeaderValue(self.allow_origin)) return error.InvalidCorsOrigin;
        if (std.mem.eql(u8, self.allow_origin, "*") and self.allow_credentials) return error.WildcardCredentials;
        if (!isHeaderValue(self.allow_methods) or !isHeaderValue(self.allow_headers)) return error.InvalidCorsHeader;
    }

    pub fn originAllowed(self: Policy, origin_value: []const u8) bool {
        return self.allow_origin.len != 0 and (std.mem.eql(u8, self.allow_origin, "*") or std.mem.eql(u8, self.allow_origin, origin_value));
    }

    pub fn origin(self: Policy, req: request.Request) ?[]const u8 {
        const value = req.header("origin") orelse return null;
        return if (self.originAllowed(value)) value else null;
    }

    pub fn allowsMethod(self: Policy, method: []const u8) bool {
        return listContains(self.allow_methods, method);
    }

    pub fn allowsHeaders(self: Policy, requested: []const u8) bool {
        if (requested.len == 0) return true;
        if (std.mem.eql(u8, std.mem.trim(u8, self.allow_headers, " \t"), "*")) return true;
        var values = std.mem.splitScalar(u8, requested, ',');
        while (values.next()) |value| {
            if (!listContains(self.allow_headers, std.mem.trim(u8, value, " \t"))) return false;
        }
        return true;
    }
};

fn listContains(list: []const u8, wanted: []const u8) bool {
    var values = std.mem.splitScalar(u8, list, ',');
    while (values.next()) |value| {
        if (std.ascii.eqlIgnoreCase(std.mem.trim(u8, value, " \t"), wanted)) return true;
    }
    return false;
}

fn isHeaderValue(value: []const u8) bool {
    for (value) |byte| if ((byte < 32 and byte != '\t') or byte == 127) return false;
    return true;
}

test "cors policy rejects wildcard credentials and matches explicit origins" {
    try std.testing.expectError(error.WildcardCredentials, (Policy{ .allow_credentials = true }).validate());
    const policy = Policy{ .allow_origin = "https://example.test", .allow_credentials = true };
    try policy.validate();
    try std.testing.expect(policy.allowsMethod("GET"));
    try std.testing.expect(!policy.allowsMethod("CONNECT"));
    const req = try request.Request.init(.GET, "/", &.{.{ .name = "Origin", .value = "https://example.test" }}, "");
    try std.testing.expectEqualStrings("https://example.test", policy.origin(req).?);
}
