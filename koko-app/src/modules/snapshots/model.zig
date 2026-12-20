pub const Snapshot = struct {
    namespace: []const u8,
    name: []const u8,
    created_at_unix_ms: i64,
    metadata_json: []const u8 = "{}",
};
