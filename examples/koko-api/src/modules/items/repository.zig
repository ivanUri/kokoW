const w = @import("kokow");

pub const Repository = struct {
    database: *w.database.Database,

    pub fn list(self: Repository, ctx: *w.Context) !w.database.Result {
        return self.database.queryWithOptions(acquireOptions(ctx, 2000), ctx.allocator, .{
            .sql = "SELECT id, name, created_at::text FROM kokow_items ORDER BY id DESC LIMIT 100",
        });
    }

    pub fn get(self: Repository, ctx: *w.Context, id: i64) !w.database.Result {
        return self.database.queryWithOptions(acquireOptions(ctx, 2000), ctx.allocator, .{
            .sql = "SELECT id, name, created_at::text FROM kokow_items WHERE id = $1",
            .params = &.{.{ .integer = id }},
        });
    }

    pub fn create(self: Repository, ctx: *w.Context, name: []const u8) !w.database.Result {
        return self.database.queryWithOptions(acquireOptions(ctx, 2000), ctx.allocator, .{
            .sql = "INSERT INTO kokow_items (name) VALUES ($1) RETURNING id, name, created_at::text",
            .params = &.{.{ .text = name }},
        });
    }

    pub fn update(self: Repository, ctx: *w.Context, id: i64, name: []const u8) !w.database.Result {
        return self.database.queryWithOptions(acquireOptions(ctx, 2000), ctx.allocator, .{
            .sql = "UPDATE kokow_items SET name = $2 WHERE id = $1 RETURNING id, name, created_at::text",
            .params = &.{ .{ .integer = id }, .{ .text = name } },
        });
    }

    pub fn delete(self: Repository, ctx: *w.Context, id: i64) !w.database.ExecResult {
        return self.database.executeWithOptions(acquireOptions(ctx, 2000), .{
            .sql = "DELETE FROM kokow_items WHERE id = $1",
            .params = &.{.{ .integer = id }},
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
