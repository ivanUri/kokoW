pub const Status = enum { active, unavailable, removed, unknown };

pub const Variant = struct {
    model_id: u64,
    product_id: u64,
    name: []const u8,
    attributes_json: []const u8,
    image_url: ?[]const u8 = null,
    status: Status = .unknown,
};
