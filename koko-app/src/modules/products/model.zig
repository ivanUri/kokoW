pub const Status = enum { active, inaccessible, removed, unknown };

pub const Product = struct {
    product_id: u64,
    shop_id: u64,
    name: []const u8,
    url: []const u8,
    description: ?[]const u8 = null,
    category: ?[]const u8 = null,
    brand: ?[]const u8 = null,
    status: Status = .unknown,
    first_seen_unix_ms: i64,
    last_seen_unix_ms: i64,
};
