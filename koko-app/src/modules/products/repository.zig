const std = @import("std");
const storage = @import("../../infrastructure/storage/kokob/client.zig");

pub const Repository = struct {
    client: *storage.Client,

    pub fn save(self: *Repository, id: u64, shop_id: u64, name: []const u8, url: []const u8) !void {
        if (std.mem.indexOfScalar(u8, name, '|') != null) return error.InvalidName;
        var key: [40]u8 = undefined;
        const key_slice = try std.fmt.bufPrint(&key, "product-{d}", .{id});
        var metadata: [4096]u8 = undefined;
        const metadata_slice = try std.fmt.bufPrint(&metadata, "{d}|{s}|{s}", .{ shop_id, name, url });
        _ = try self.client.putRevision(key_slice, name, metadata_slice);
    }

    pub fn list(self: *const Repository, allocator: std.mem.Allocator) ![]ProductRecord {
        var page = try self.client.objects(.{ .limit = 1024 });
        defer page.deinit(self.client.allocator);
        var rows = try allocator.alloc(ProductRecord, page.items.len);
        var used: usize = 0;
        errdefer {
            for (rows[0..used]) |row| row.deinit(allocator);
            allocator.free(rows);
        }
        for (page.items) |object| {
            const object_name = object.name.slice();
            if (!std.mem.startsWith(u8, object_name, "product-")) continue;
            const id = std.fmt.parseInt(u64, object_name[8..], 10) catch continue;
            var revision = self.client.head(object_name) catch continue;
            defer revision.deinit(self.client.allocator);
            const separator = std.mem.indexOfScalar(u8, revision.metadata, '|') orelse continue;
            const rest = revision.metadata[separator + 1 ..];
            const name_separator = std.mem.indexOfScalar(u8, rest, '|') orelse continue;
            const shop_id = std.fmt.parseInt(u64, revision.metadata[0..separator], 10) catch continue;
            rows[used] = .{
                .id = id,
                .shop_id = shop_id,
                .name = try allocator.dupe(u8, rest[0..name_separator]),
                .url = try allocator.dupe(u8, rest[name_separator + 1 ..]),
            };
            used += 1;
        }
        return rows[0..used];
    }
};

pub const ProductRecord = struct {
    id: u64,
    shop_id: u64,
    name: []u8,
    url: []u8,

    pub fn deinit(self: ProductRecord, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
        allocator.free(self.url);
    }
};
