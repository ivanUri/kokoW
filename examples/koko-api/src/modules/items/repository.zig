const w = @import("kokow");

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

    pub fn create(self: Repository, ctx: *w.Context, owner: []const u8, name: []const u8) !w.database.Result {
        return self.database.queryWithOptions(acquireOptions(ctx, 2000), ctx.allocator, .{
            .sql = "INSERT INTO kokow_items (name, owner_id) VALUES ($1, $2) RETURNING id, name, created_at::text",
            .params = &.{ .{ .text = name }, .{ .text = owner } },
        });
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
