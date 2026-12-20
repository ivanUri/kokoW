const std = @import("std");
const w = @import("kokow");
const contract = @import("watch_contract");
const source = @import("../../infrastructure/sources/shopee/url.zig");
const Repository = @import("repository.zig").Repository;

pub const Service = struct {
    repository: *Repository,

    pub fn register(self: *Service, ctx: *w.Context, input: contract.CreateProduct) !contract.Product {
        const shop_id = std.fmt.parseInt(u64, input.shop_id, 10) catch return error.InvalidField;
        if (input.name.len == 0 or input.name.len > 256) return error.InvalidName;
        var normalized = try source.parse(ctx.allocator, input.url);
        defer normalized.deinit();
        const product_id = normalized.product_id orelse return error.InvalidShopeeUrl;
        if (normalized.shop_id) |url_shop_id| if (url_shop_id != shop_id) return error.InvalidField;
        try self.repository.save(product_id, shop_id, input.name, normalized.url);
        return .{
            .id = try std.fmt.allocPrint(ctx.allocator, "{d}", .{product_id}),
            .shop_id = try std.fmt.allocPrint(ctx.allocator, "{d}", .{shop_id}),
            .name = try ctx.allocator.dupe(u8, input.name),
            .url = try ctx.allocator.dupe(u8, normalized.url),
            .status = "active",
        };
    }

    pub fn list(self: *const Service, ctx: *w.Context, _: ?contract.EmptyInput) !contract.ProductList {
        const rows = try self.repository.list(ctx.allocator);
        defer {
            for (rows) |row| row.deinit(ctx.allocator);
            ctx.allocator.free(rows);
        }
        var result = try ctx.allocator.alloc(contract.Product, rows.len);
        for (rows, 0..) |row, index| {
            result[index] = .{
                .id = try std.fmt.allocPrint(ctx.allocator, "{d}", .{row.id}),
                .shop_id = try std.fmt.allocPrint(ctx.allocator, "{d}", .{row.shop_id}),
                .name = try ctx.allocator.dupe(u8, row.name),
                .url = try ctx.allocator.dupe(u8, row.url),
                .status = "active",
            };
        }
        return result;
    }
};
