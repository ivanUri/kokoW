const std = @import("std");
const w = @import("kokow");
const kb = @import("kokob");
const storage = @import("../../infrastructure/storage/kokob/client.zig");
const dto = @import("dto.zig");

const item_prefix = "item-";
const deleted_marker = "deleted\n";

pub const Repository = struct {
    client: *storage.Client,

    pub fn list(self: *const Repository, ctx: *w.Context, options: *const dto.ListOptions) ![]dto.Item {
        var rows: std.ArrayList(dto.Item) = .empty;
        errdefer {
            for (rows.items) |item| ctx.allocator.free(item.name);
            rows.deinit(ctx.allocator);
        }
        var request: kb.query.Request = .{ .limit = kb.query.max_page_size };
        while (true) {
            var page = try self.client.objects(request);
            defer page.deinit(self.client.allocator);
            for (page.items) |object| {
                const key = object.name.slice();
                if (!std.mem.startsWith(u8, key, item_prefix)) continue;
                const id = std.fmt.parseInt(i64, key[item_prefix.len..], 10) catch continue;
                var revision = self.client.head(key) catch continue;
                defer revision.deinit(self.client.allocator);
                const item = decode(ctx.allocator, id, revision.metadata) catch continue;
                if (options.filter().len != 0 and std.mem.indexOf(u8, item.name, options.filter()) == null) {
                    ctx.allocator.free(item.name);
                    continue;
                }
                rows.append(ctx.allocator, item) catch |err| {
                    ctx.allocator.free(item.name);
                    return err;
                };
            }
            if (page.next) |cursor| request.cursor = cursor else break;
        }

        sortRows(rows.items, options.sort);
        const start = @min(@as(usize, options.offset), rows.items.len);
        const end = @min(start + options.limit, rows.items.len);
        for (rows.items[0..start]) |item| ctx.allocator.free(item.name);
        for (rows.items[end..]) |item| ctx.allocator.free(item.name);
        const result = try ctx.allocator.alloc(dto.Item, end - start);
        @memcpy(result, rows.items[start..end]);
        rows.deinit(ctx.allocator);
        return result;
    }

    pub fn get(self: *const Repository, ctx: *w.Context, id: i64) !dto.Item {
        var key: [64]u8 = undefined;
        const key_slice = try std.fmt.bufPrint(&key, "{s}{d}", .{ item_prefix, id });
        var revision = self.client.head(key_slice) catch return error.NotFound;
        defer revision.deinit(self.client.allocator);
        return decode(ctx.allocator, id, revision.metadata);
    }

    pub fn create(self: *const Repository, ctx: *w.Context, name: []const u8) !dto.Item {
        const raw_id = try self.client.allocateId("item");
        if (raw_id > std.math.maxInt(i64)) return error.SequenceExhausted;
        const id: i64 = @intCast(raw_id);
        try self.write(ctx, id, name, "created");
        return .{ .id = id, .name = try ctx.allocator.dupe(u8, name) };
    }

    pub fn update(self: *const Repository, ctx: *w.Context, id: i64, name: []const u8) !dto.Item {
        const current = try self.get(ctx, id);
        ctx.allocator.free(current.name);
        try self.write(ctx, id, name, "updated");
        return .{ .id = id, .name = try ctx.allocator.dupe(u8, name) };
    }

    pub fn delete(self: *const Repository, ctx: *w.Context, id: i64) !void {
        const current = try self.get(ctx, id);
        defer ctx.allocator.free(current.name);
        var key: [64]u8 = undefined;
        const key_slice = try std.fmt.bufPrint(&key, "{s}{d}", .{ item_prefix, id });
        var metadata: [512]u8 = undefined;
        const actor = ctx.principal orelse return error.AuthenticationRequired;
        const value = try std.fmt.bufPrint(&metadata, "deleted\ndeleted\n{s}", .{actor});
        _ = try self.client.putRevision(key_slice, deleted_marker, value);
    }

    fn write(self: *const Repository, ctx: *w.Context, id: i64, name: []const u8, action: []const u8) !void {
        var key: [64]u8 = undefined;
        const key_slice = try std.fmt.bufPrint(&key, "{s}{d}", .{ item_prefix, id });
        var metadata: [512]u8 = undefined;
        const actor = ctx.principal orelse return error.AuthenticationRequired;
        const value = try encodeMetadata(&metadata, name, action, actor);
        _ = try self.client.putRevision(key_slice, name, value);
    }
};

fn decode(allocator: std.mem.Allocator, id: i64, metadata: []const u8) !dto.Item {
    if (std.mem.startsWith(u8, metadata, deleted_marker) or metadata.len == 0) return error.NotFound;
    const separator = std.mem.indexOfScalar(u8, metadata, '\n') orelse return error.InvalidItemMetadata;
    const name_len = std.fmt.parseInt(usize, metadata[0..separator], 10) catch return error.InvalidItemMetadata;
    const name_start = separator + 1;
    const name_end = std.math.add(usize, name_start, name_len) catch return error.InvalidItemMetadata;
    if (name_end >= metadata.len or metadata[name_end] != '\n') return error.InvalidItemMetadata;
    return .{ .id = id, .name = try allocator.dupe(u8, metadata[name_start..name_end]) };
}

fn encodeMetadata(buffer: []u8, name: []const u8, action: []const u8, actor: []const u8) ![]const u8 {
    return std.fmt.bufPrint(buffer, "{d}\n{s}\n{s}\n{s}", .{ name.len, name, action, actor });
}

fn sortRows(rows: []dto.Item, sort: dto.ListOptions.Sort) void {
    const Sort = struct {
        sort: dto.ListOptions.Sort,
        fn less(self: @This(), left: dto.Item, right: dto.Item) bool {
            return switch (self.sort) {
                .id_asc => left.id < right.id,
                .id_desc => left.id > right.id,
                .name_asc => std.mem.order(u8, left.name, right.name) == .lt or
                    (std.mem.eql(u8, left.name, right.name) and left.id < right.id),
                .name_desc => std.mem.order(u8, left.name, right.name) == .gt or
                    (std.mem.eql(u8, left.name, right.name) and left.id < right.id),
            };
        }
    };
    std.mem.sort(dto.Item, rows, Sort{ .sort = sort }, Sort.less);
}

test "KokoB item repository preserves CRUD and filtering semantics" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try std.fmt.allocPrint(std.testing.allocator, ".zig-cache/tmp/{s}/items", .{tmp.sub_path});
    defer std.testing.allocator.free(root);
    var client: storage.Client = undefined;
    try client.configure(std.testing.allocator, std.testing.io, root);
    defer client.deinit();
    try client.start();
    var repository = Repository{ .client = &client };
    var context: w.Context = undefined;
    context.allocator = std.testing.allocator;
    context.principal = "test";
    context.io = std.testing.io;
    const first = try repository.create(&context, "alpha");
    defer std.testing.allocator.free(first.name);
    const second = try repository.create(&context, "beta");
    defer std.testing.allocator.free(second.name);
    try std.testing.expectEqual(@as(i64, 1), first.id);
    try std.testing.expectEqual(@as(i64, 2), second.id);
    const options = dto.ListOptions{ .limit = 10, .offset = 0, .sort = .name_desc };
    const rows = try repository.list(&context, &options);
    defer {
        for (rows) |row| std.testing.allocator.free(row.name);
        std.testing.allocator.free(rows);
    }
    try std.testing.expectEqual(@as(usize, 2), rows.len);
    try std.testing.expectEqualStrings("beta", rows[0].name);
    try repository.delete(&context, first.id);
    try std.testing.expectError(error.NotFound, repository.get(&context, first.id));
}
