const std = @import("std");
const w = @import("kokow");
const contract = @import("watch_contract");
const source = @import("../../infrastructure/sources/shopee/url.zig");
const Repository = @import("repository.zig").Repository;

pub const Service = struct {
    repository: *Repository,

    pub fn register(self: *Service, ctx: *w.Context, input: contract.CreateShop) !contract.Shop {
        const normalized = try source.parse(ctx.allocator, input.url);
        const id = normalized.shop_id orelse stableId(normalized.url);
        var key: [32]u8 = undefined;
        _ = try std.fmt.bufPrint(&key, "shop-{d}", .{id});
        try self.repository.save(id, normalized.url);
        return .{
            .id = try std.fmt.allocPrint(ctx.allocator, "{d}", .{id}),
            .url = normalized.url,
            .status = "active",
        };
    }

    pub fn list(self: *Service, ctx: *w.Context, _: ?contract.EmptyInput) !contract.ShopList {
        const rows = try self.repository.list(ctx.allocator);
        var result = try ctx.allocator.alloc(contract.Shop, rows.len);
        for (rows, 0..) |row, index| {
            result[index] = .{
                .id = try std.fmt.allocPrint(ctx.allocator, "{d}", .{row.id}),
                .url = row.url,
                .status = "active",
            };
        }
        ctx.allocator.free(rows);
        return result;
    }

    fn stableId(value: []const u8) u64 {
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(value, &digest, .{});
        return std.mem.readInt(u64, digest[0..8], .big);
    }
};
