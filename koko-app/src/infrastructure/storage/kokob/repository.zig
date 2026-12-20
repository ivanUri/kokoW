const std = @import("std");
const kb = @import("kokob");
const Client = @import("client.zig").Client;

pub const Kind = enum { shop, product, variant, price, snapshot, job, alert };

pub const Repository = struct {
    storage: *Client,

    pub fn key(allocator: std.mem.Allocator, kind: Kind, id: u64) ![]u8 {
        return std.fmt.allocPrint(allocator, "{s}-{d}", .{ @tagName(kind), id });
    }

    pub fn write(self: *Repository, allocator: std.mem.Allocator, kind: Kind, id: u64, payload: []const u8, metadata: []const u8) !kb.ids.RevisionId {
        const logical_key = try key(allocator, kind, id);
        defer allocator.free(logical_key);
        return self.storage.putRevision(logical_key, payload, metadata);
    }

    pub fn readHeadMetadata(self: *const Repository, allocator: std.mem.Allocator, kind: Kind, id: u64) ![]u8 {
        const logical_key = try key(allocator, kind, id);
        defer allocator.free(logical_key);
        var revision = try self.storage.head(logical_key);
        defer revision.deinit(self.storage.allocator);
        return try allocator.dupe(u8, revision.metadata);
    }

    pub fn history(self: *const Repository, allocator: std.mem.Allocator, kind: Kind, id: u64) ![]kb.ids.RevisionId {
        const logical_key = try key(allocator, kind, id);
        defer allocator.free(logical_key);
        return self.storage.history(logical_key);
    }
};

test "KokoWatch storage keys are namespaced and deterministic" {
    const key_a = try Repository.key(std.testing.allocator, .price, 42);
    defer std.testing.allocator.free(key_a);
    const key_b = try Repository.key(std.testing.allocator, .price, 42);
    defer std.testing.allocator.free(key_b);
    try std.testing.expectEqualStrings("price-42", key_a);
    try std.testing.expectEqualStrings(key_a, key_b);
}
