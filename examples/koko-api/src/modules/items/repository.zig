const std = @import("std");
const w = @import("kokow");
const model = @import("model.zig");

pub const Repository = struct {
    database: *w.database.Database,

    pub fn list(self: Repository, ctx: *w.Context, owner: []const u8) !w.database.Result {
        return self.database.queryWithOptions(acquireOptions(ctx, 2000), ctx.allocator, .{
            .sql = "SELECT id, name, created_at::text FROM kokow_items WHERE owner_id = $1 ORDER BY id DESC LIMIT 100",
            .params = &.{.{ .text = owner }},
        });
    }

    pub fn get(self: Repository, ctx: *w.Context, owner: []const u8, id: i64) !w.database.Result {
        return self.database.queryWithOptions(acquireOptions(ctx, 2000), ctx.allocator, .{
            .sql = "SELECT id, name, created_at::text FROM kokow_items WHERE id = $1 AND owner_id = $2",
            .params = &.{ .{ .integer = id }, .{ .text = owner } },
        });
    }

    /// Reservation, item creation and immutable response snapshot commit together.
    /// Unique (owner,key) serializes retry races across processes. An identical
    /// retry after an ambiguous response reads the originally committed result.
    pub fn create(self: Repository, ctx: *w.Context, owner: []const u8, key: []const u8, name: []const u8) !model.Item {
        var lease = try self.database.acquire(acquireOptions(ctx, 2000));
        defer lease.release();
        var tx = try lease.begin();
        defer tx.deinit();
        _ = try tx.execute(.{ .sql = "SET TRANSACTION ISOLATION LEVEL READ COMMITTED" });
        const scoped = [_]w.database.Value{ .{ .text = owner }, .{ .text = key } };
        _ = try tx.execute(.{
            .sql = "DELETE FROM kokow_item_create_keys WHERE owner_id = $1 AND request_key = $2 AND expires_at <= CURRENT_TIMESTAMP",
            .params = &scoped,
        });
        const reservation = try tx.execute(.{
            .sql = "INSERT INTO kokow_item_create_keys (owner_id, request_key, request_name) VALUES ($1, $2, $3) ON CONFLICT (owner_id, request_key) DO NOTHING",
            .params = &.{ scoped[0], scoped[1], .{ .text = name } },
        });
        const item = if (reservation.affected_rows == 0) replay: {
            // Separate statement under READ COMMITTED sees the winning commit
            // after the INSERT waited on the primary key.
            var snapshot = try tx.query(ctx.allocator, .{
                .sql = "SELECT response_id, response_name, response_created_at, request_name FROM kokow_item_create_keys WHERE owner_id = $1 AND request_key = $2 FOR UPDATE",
                .params = &scoped,
            });
            defer snapshot.deinit();
            const row = snapshot.row(0) orelse return error.InvalidDatabaseRow;
            if (row.len != 4 or row[3] != .text) return error.InvalidDatabaseRow;
            if (!std.mem.eql(u8, row[3].text, name)) return error.IdempotencyConflict;
            break :replay try model.fromRow(ctx.allocator, row);
        } else inserted: {
            try ctx.check();
            var result = try tx.query(ctx.allocator, .{
                .sql = "INSERT INTO kokow_items (name, owner_id) VALUES ($1, $2) RETURNING id, name, created_at::text",
                .params = &.{ .{ .text = name }, scoped[0] },
            });
            defer result.deinit();
            const created = try model.fromRow(ctx.allocator, result.row(0) orelse return error.InvalidDatabaseRow);
            const updated = try tx.execute(.{
                .sql = "UPDATE kokow_item_create_keys SET response_id = $3, response_name = $4, response_created_at = $5 WHERE owner_id = $1 AND request_key = $2",
                .params = &.{ scoped[0], scoped[1], .{ .integer = created.id }, .{ .text = created.name }, .{ .text = created.created_at } },
            });
            if (updated.affected_rows != 1) return error.InvalidDatabaseRow;
            break :inserted created;
        };
        try tx.commit();
        return item;
    }

    pub fn update(self: Repository, ctx: *w.Context, owner: []const u8, id: i64, name: []const u8) !w.database.Result {
        return self.database.queryWithOptions(acquireOptions(ctx, 2000), ctx.allocator, .{
            .sql = "UPDATE kokow_items SET name = $3 WHERE id = $1 AND owner_id = $2 RETURNING id, name, created_at::text",
            .params = &.{ .{ .integer = id }, .{ .text = owner }, .{ .text = name } },
        });
    }

    pub fn delete(self: Repository, ctx: *w.Context, owner: []const u8, id: i64) !w.database.ExecResult {
        return self.database.executeWithOptions(acquireOptions(ctx, 2000), .{
            .sql = "DELETE FROM kokow_items WHERE id = $1 AND owner_id = $2",
            .params = &.{ .{ .integer = id }, .{ .text = owner } },
        });
    }
};

/// Acquisition observes the request cancellation and deadline. Driver
/// execution itself remains synchronous and uses PostgreSQL timeouts.
pub fn acquireOptions(ctx: *w.Context, timeout_ms: u64) w.database.AcquireOptions {
    return .{
        .timeout_ms = if (ctx.io != null) timeout_ms else null,
        .io = ctx.io,
        .cancellation = .{ .context = ctx, .is_cancelled = contextCanceled },
    };
}

fn contextCanceled(raw: *anyopaque) bool {
    const ctx: *const w.Context = @ptrCast(@alignCast(raw));
    ctx.check() catch return true;
    return false;
}
