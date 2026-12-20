const std = @import("std");
const w = @import("kokow");
const contract = @import("watch_contract");
const Repository = @import("repository.zig").Repository;

pub const Service = struct {
    repository: *Repository,

    pub fn record(self: *Service, ctx: *w.Context, input: contract.RecordPrice) !contract.Price {
        const product_id = try numericId(input.product_id);
        _ = product_id;
        if (input.listed_minor < 0 or input.current_minor < 0 or !validDate(input.observed_at)) return error.InvalidField;
        const id = stableId(input);
        try self.repository.save(id, input.product_id, input.variant_id, input.currency, input.listed_minor, input.current_minor, input.availability, input.observed_at);
        return toContract(ctx.allocator, .{ .id = id, .product_id = input.product_id, .variant_id = input.variant_id, .currency = input.currency, .listed_minor = input.listed_minor, .current_minor = input.current_minor, .availability = input.availability, .observed_at = input.observed_at });
    }

    pub fn history(self: *const Service, ctx: *w.Context, input: contract.ProductId) !contract.PriceList {
        _ = try numericId(input.product_id);
        const rows = try self.repository.history(ctx.allocator, input.product_id);
        defer {
            for (rows) |row| row.deinit(ctx.allocator);
            ctx.allocator.free(rows);
        }
        var result = try ctx.allocator.alloc(contract.Price, rows.len);
        for (rows, 0..) |row, index| result[index] = try toContract(ctx.allocator, row);
        return result;
    }
};

fn numericId(value: []const u8) !u64 {
    return std.fmt.parseInt(u64, value, 10) catch error.InvalidField;
}

fn stableId(input: contract.RecordPrice) u64 {
    var hasher = std.crypto.hash.sha2.Sha256.init(.{});
    hasher.update(input.product_id);
    hasher.update("|");
    hasher.update(input.variant_id);
    hasher.update("|");
    hasher.update(input.currency);
    hasher.update("|");
    var numbers: [64]u8 = undefined;
    const encoded = std.fmt.bufPrint(&numbers, "{d}|{d}|{s}|{s}", .{ input.listed_minor, input.current_minor, input.availability, input.observed_at }) catch unreachable;
    hasher.update(encoded);
    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    return std.mem.readInt(u64, digest[0..8], .big);
}

fn toContract(allocator: std.mem.Allocator, row: anytype) !contract.Price {
    return .{
        .id = try std.fmt.allocPrint(allocator, "{d}", .{row.id}),
        .product_id = try allocator.dupe(u8, row.product_id),
        .variant_id = try allocator.dupe(u8, row.variant_id),
        .currency = try allocator.dupe(u8, row.currency),
        .listed_minor = row.listed_minor,
        .current_minor = row.current_minor,
        .availability = try allocator.dupe(u8, row.availability),
        .observed_at = try allocator.dupe(u8, row.observed_at),
    };
}

fn validDate(value: []const u8) bool {
    if (value.len != 10 or value[4] != '-' or value[7] != '-') return false;
    for (value, 0..) |byte, index| if (index != 4 and index != 7 and (byte < '0' or byte > '9')) return false;
    return true;
}
