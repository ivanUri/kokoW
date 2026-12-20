const w = @import("kokow");
const database = @import("../../infrastructure/database/client.zig");
const dto = @import("dto.zig");

pub const Repository = struct {
    client: *database.Client,

    pub fn list(self: *const Repository, ctx: *w.Context, options: *const dto.ListOptions) ![]dto.Item {
        const select = "SELECT id, name FROM koko_app_items WHERE $1::text = '' OR strpos(name, $1::text) > 0 ORDER BY ";
        const page = " LIMIT $2 OFFSET $3";
        const statement = switch (options.sort) {
            .id_asc => select ++ "id ASC" ++ page,
            .id_desc => select ++ "id DESC" ++ page,
            .name_asc => select ++ "name ASC, id ASC" ++ page,
            .name_desc => select ++ "name DESC, id ASC" ++ page,
        };
        var result = try self.client.query(ctx, .{
            .sql = statement,
            .params = &.{ .{ .text = options.filter() }, .{ .integer = options.limit }, .{ .integer = options.offset } },
        });
        defer result.deinit();
        const items = try ctx.allocator.alloc(dto.Item, result.rows.items.len);
        var written: usize = 0;
        errdefer {
            for (items[0..written]) |item| ctx.allocator.free(item.name);
            ctx.allocator.free(items);
        }
        for (result.rows.items, items) |row, *item| {
            item.* = try dto.fromRow(ctx.allocator, row);
            written += 1;
        }
        return items;
    }

    pub fn get(self: *const Repository, ctx: *w.Context, id: i64) !dto.Item {
        return self.one(ctx, .{ .sql = "SELECT id, name FROM koko_app_items WHERE id = $1", .params = &.{.{ .integer = id }} });
    }

    pub fn create(self: *const Repository, ctx: *w.Context, name: []const u8) !dto.Item {
        return self.one(ctx, .{
            .sql = audited("INSERT INTO koko_app_items (name) VALUES ($2) RETURNING id, name", "created"),
            .params = &.{ try actor(ctx), .{ .text = name } },
        });
    }

    pub fn update(self: *const Repository, ctx: *w.Context, id: i64, name: []const u8) !dto.Item {
        return self.one(ctx, .{
            .sql = audited("UPDATE koko_app_items SET name = $3 WHERE id = $2 RETURNING id, name", "updated"),
            .params = &.{ try actor(ctx), .{ .integer = id }, .{ .text = name } },
        });
    }

    pub fn delete(self: *const Repository, ctx: *w.Context, id: i64) !void {
        var result = try self.client.query(ctx, .{
            .sql = audited("DELETE FROM koko_app_items WHERE id = $2 RETURNING id, name", "deleted"),
            .params = &.{ try actor(ctx), .{ .integer = id } },
        });
        defer result.deinit();
        if (result.row(0) == null) return error.NotFound;
    }

    fn actor(ctx: *const w.Context) !w.database.Value {
        return .{ .text = ctx.principal orelse return error.AuthenticationRequired };
    }

    fn audited(comptime mutation: []const u8, comptime action: []const u8) []const u8 {
        return "WITH changed AS (" ++ mutation ++ "), audit AS (" ++
            "INSERT INTO koko_app_item_audit (item_id, actor, action) SELECT id, $1, '" ++ action ++
            "' FROM changed RETURNING item_id) SELECT changed.id, changed.name FROM changed JOIN audit ON changed.id = audit.item_id";
    }

    fn one(self: *const Repository, ctx: *w.Context, statement: w.database.Query) !dto.Item {
        var result = try self.client.query(ctx, statement);
        defer result.deinit();
        return dto.fromRow(ctx.allocator, result.row(0) orelse return error.NotFound);
    }
};
