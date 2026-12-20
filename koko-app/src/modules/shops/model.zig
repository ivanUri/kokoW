pub const Status = enum { active, inaccessible, removed, unknown };

pub const Shop = struct {
    platform: []const u8 = "shopee_vn",
    shop_id: u64,
    name: []const u8,
    url: []const u8,
    status: Status = .unknown,
    first_seen_unix_ms: i64,
    last_seen_unix_ms: i64,
    last_successful_collection_unix_ms: ?i64 = null,
};
