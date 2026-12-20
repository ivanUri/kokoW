const std = @import("std");
const storage = @import("../../infrastructure/storage/kokob/client.zig");

pub const Repository = struct {
    client: *storage.Client,

    pub fn save(self: *Repository, id: u64, normalized_url: []const u8) !void {
        var key: [32]u8 = undefined;
        const key_slice = try std.fmt.bufPrint(&key, "shop-{d}", .{id});
        _ = try self.client.putRevision(key_slice, normalized_url, normalized_url);
    }

    pub fn list(self: *const Repository, allocator: std.mem.Allocator) ![]ShopRecord {
        var rows: std.ArrayList(ShopRecord) = .empty;
        errdefer {
            for (rows.items) |row| allocator.free(row.url);
            rows.deinit(allocator);
        }
        var request: @import("kokob").query.Request = .{ .limit = 1024 };
        while (true) {
            var page = try self.client.objects(request);
            defer page.deinit(self.client.allocator);
            for (page.items) |object| {
                const name = object.name.slice();
                if (!std.mem.startsWith(u8, name, "shop-")) continue;
                const id = std.fmt.parseInt(u64, name[5..], 10) catch continue;
                var revision = self.client.head(name) catch continue;
                const url = allocator.dupe(u8, revision.metadata) catch |err| {
                    revision.deinit(self.client.allocator);
                    return err;
                };
                revision.deinit(self.client.allocator);
                rows.append(allocator, .{ .id = id, .url = url }) catch |err| {
                    allocator.free(url);
                    return err;
                };
            }
            if (page.next) |cursor| request.cursor = cursor else break;
        }
        return rows.toOwnedSlice(allocator);
    }
};

pub const ShopRecord = struct { id: u64, url: []u8 };
