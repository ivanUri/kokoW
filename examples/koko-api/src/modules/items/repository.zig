const w = @import("kokow");

pub const Repository = struct {
    database: *w.database.Database,

    pub fn list(self: Repository, ctx: *w.Context) !w.database.Result {
        return self.database.queryWithOptions(.{ .timeout_ms = 2000, .io = ctx.io }, ctx.allocator, .{
            .sql = "SELECT id, name, created_at::text FROM kokow_items ORDER BY id DESC LIMIT 100",
        });
    }

    pub fn get(self: Repository, ctx: *w.Context, id: i64) !w.database.Result {
        return self.database.queryWithOptions(.{ .timeout_ms = 2000, .io = ctx.io }, ctx.allocator, .{
            .sql = "SELECT id, name, created_at::text FROM kokow_items WHERE id = $1",
            .params = &.{.{ .integer = id }},
        });
    }

    pub fn create(self: Repository, ctx: *w.Context, name: []const u8) !w.database.Result {
        return self.database.queryWithOptions(.{ .timeout_ms = 2000, .io = ctx.io }, ctx.allocator, .{
            .sql = "INSERT INTO kokow_items (name) VALUES ($1) RETURNING id, name, created_at::text",
            .params = &.{.{ .text = name }},
        });
    }

    pub fn delete(self: Repository, ctx: *w.Context, id: i64) !w.database.ExecResult {
        return self.database.executeWithOptions(.{ .timeout_ms = 2000, .io = ctx.io }, .{
            .sql = "DELETE FROM kokow_items WHERE id = $1",
            .params = &.{.{ .integer = id }},
        });
    }
};
