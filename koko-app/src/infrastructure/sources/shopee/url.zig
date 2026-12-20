const std = @import("std");

pub const Normalized = struct {
    allocator: std.mem.Allocator,
    url: []u8,
    shop_id: ?u64 = null,
    product_id: ?u64 = null,
    model_id: ?u64 = null,

    pub fn deinit(self: *Normalized) void {
        self.allocator.free(self.url);
        self.* = undefined;
    }
};

fn before(value: []const u8, marker: u8) []const u8 {
    return if (std.mem.indexOfScalar(u8, value, marker)) |index| value[0..index] else value;
}

fn number(value: []const u8) ?u64 {
    return std.fmt.parseInt(u64, value, 10) catch null;
}

pub fn parse(allocator: std.mem.Allocator, raw: []const u8) !Normalized {
    var rest = raw;
    if (std.mem.startsWith(u8, rest, "https://")) rest = rest[8..] else if (std.mem.startsWith(u8, rest, "http://")) rest = rest[7..] else return error.InvalidShopeeUrl;

    const slash = std.mem.indexOfScalar(u8, rest, '/') orelse return error.InvalidShopeeUrl;
    const host = rest[0..slash];
    if (!std.ascii.eqlIgnoreCase(host, "shopee.vn") and !std.ascii.eqlIgnoreCase(host, "www.shopee.vn")) return error.UnsupportedShopeeHost;
    var path = before(rest[slash..], '?');
    path = before(path, '#');
    while (path.len > 1 and path[path.len - 1] == '/') path = path[0 .. path.len - 1];
    if (path.len <= 1) return error.InvalidShopeeUrl;

    var result = Normalized{ .allocator = allocator, .url = undefined };
    errdefer result.deinit();
    result.url = try std.fmt.allocPrint(allocator, "https://shopee.vn{s}", .{path});

    var segments: [4][]const u8 = undefined;
    var count: usize = 0;
    var iterator = std.mem.splitScalar(u8, path[1..], '/');
    while (iterator.next()) |segment| {
        if (segment.len == 0) continue;
        if (count == segments.len) break;
        segments[count] = segment;
        count += 1;
    }
    if (count == 0) return error.InvalidShopeeUrl;

    if (count >= 2 and std.mem.startsWith(u8, segments[count - 1], "i.")) {
        var ids = std.mem.splitScalar(u8, segments[count - 1][2..], '.');
        result.product_id = if (ids.next()) |value| number(value) else null;
        result.model_id = if (ids.next()) |value| number(value) else null;
        if (result.product_id == null) return error.InvalidShopeeUrl;
    } else if (count >= 2) {
        result.shop_id = number(segments[count - 2]);
        result.product_id = number(segments[count - 1]);
        if (result.shop_id == null or result.product_id == null) return error.InvalidShopeeUrl;
    }
    return result;
}

test "Shopee URL normalization extracts product and model identifiers" {
    var parsed = try parse(std.testing.allocator, "https://www.shopee.vn/phone-shop/i.12345.67890?utm_source=test");
    defer parsed.deinit();
    try std.testing.expectEqual(@as(?u64, 12345), parsed.product_id);
    try std.testing.expectEqual(@as(?u64, 67890), parsed.model_id);
    try std.testing.expectEqualStrings("https://shopee.vn/phone-shop/i.12345.67890", parsed.url);
}

test "Shopee URL normalization rejects non-Shopee hosts" {
    try std.testing.expectError(error.UnsupportedShopeeHost, parse(std.testing.allocator, "https://example.com/shop/i.1.2"));
}
