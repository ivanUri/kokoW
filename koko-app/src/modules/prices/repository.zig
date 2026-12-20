const std = @import("std");
const storage = @import("../../infrastructure/storage/kokob/client.zig");

pub const Repository = struct {
    client: *storage.Client,

    pub fn save(self: *Repository, id: u64, product_id: []const u8, variant_id: []const u8, currency: []const u8, listed_minor: i64, current_minor: i64, availability: []const u8) !void {
        for ([_][]const u8{ product_id, variant_id, currency, availability }) |value| {
            if (value.len == 0 or std.mem.indexOfScalar(u8, value, '|') != null or value.len > 256) return error.InvalidField;
        }
        var key: [40]u8 = undefined;
        const key_slice = try std.fmt.bufPrint(&key, "price-{d}", .{id});
        var metadata: [2048]u8 = undefined;
        const metadata_slice = try std.fmt.bufPrint(&metadata, "{s}|{s}|{s}|{d}|{d}|{s}", .{ product_id, variant_id, currency, listed_minor, current_minor, availability });
        _ = try self.client.putRevision(key_slice, "price", metadata_slice);
    }

    pub fn history(self: *const Repository, allocator: std.mem.Allocator, product_id: []const u8) ![]PriceRecord {
        var page = try self.client.objects(.{ .limit = 1024 });
        defer page.deinit(self.client.allocator);
        var rows = try allocator.alloc(PriceRecord, page.items.len);
        var used: usize = 0;
        errdefer {
            for (rows[0..used]) |row| row.deinit(allocator);
            allocator.free(rows);
        }
        for (page.items) |object| {
            const object_name = object.name.slice();
            if (!std.mem.startsWith(u8, object_name, "price-")) continue;
            const id = std.fmt.parseInt(u64, object_name[6..], 10) catch continue;
            var revision = self.client.head(object_name) catch continue;
            defer revision.deinit(self.client.allocator);
            var row = decode(allocator, id, revision.metadata) catch continue;
            if (!std.mem.eql(u8, row.product_id, product_id)) {
                row.deinit(allocator);
                continue;
            }
            rows[used] = row;
            used += 1;
        }
        return rows[0..used];
    }
};

fn decode(allocator: std.mem.Allocator, id: u64, metadata: []const u8) !PriceRecord {
    var fields: [6][]const u8 = undefined;
    var it = std.mem.splitScalar(u8, metadata, '|');
    var count: usize = 0;
    while (it.next()) |field| {
        if (count == fields.len) return error.InvalidField;
        fields[count] = field;
        count += 1;
    }
    if (count != fields.len) return error.InvalidField;
    return .{
        .id = id,
        .product_id = try allocator.dupe(u8, fields[0]),
        .variant_id = try allocator.dupe(u8, fields[1]),
        .currency = try allocator.dupe(u8, fields[2]),
        .listed_minor = try std.fmt.parseInt(i64, fields[3], 10),
        .current_minor = try std.fmt.parseInt(i64, fields[4], 10),
        .availability = try allocator.dupe(u8, fields[5]),
    };
}

pub const PriceRecord = struct {
    id: u64,
    product_id: []u8,
    variant_id: []u8,
    currency: []u8,
    listed_minor: i64,
    current_minor: i64,
    availability: []u8,

    pub fn deinit(self: PriceRecord, allocator: std.mem.Allocator) void {
        allocator.free(self.product_id);
        allocator.free(self.variant_id);
        allocator.free(self.currency);
        allocator.free(self.availability);
    }
};
