const std = @import("std");
const url = @import("url.zig");

/// The source boundary deliberately contains no CAPTCHA bypass or scraping
/// fallback. A live collector is enabled only after an approved source/API
/// contract and credentials are supplied by deployment.
pub const Source = struct {
    pub fn normalizeShopUrl(_: *const Source, allocator: std.mem.Allocator, raw: []const u8) !url.Normalized {
        return url.parse(allocator, raw);
    }

    pub fn collect(_: *const Source, _: []const u8) !void {
        return error.LiveShopeeSourcePermissionRequired;
    }
};
