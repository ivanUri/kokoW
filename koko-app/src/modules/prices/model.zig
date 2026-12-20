pub const Availability = enum { available, unavailable, unknown };
pub const CollectionStatus = enum { success, partial, failed, unavailable };

/// All monetary fields are integer minor units. No floating-point value is
/// permitted in the domain model or storage adapter.
pub const Observation = struct {
    product_id: u64,
    model_id: u64,
    observed_at_unix_ms: i64,
    currency: []const u8 = "VND",
    listed_price_minor: ?i64 = null,
    current_price_minor: ?i64 = null,
    public_promotion_price_minor: ?i64 = null,
    stock_quantity: ?i64 = null,
    sold_count: ?i64 = null,
    availability: Availability = .unknown,
    source: []const u8 = "shopee_vn",
    status: CollectionStatus = .success,
    content_hash: []const u8,
};
