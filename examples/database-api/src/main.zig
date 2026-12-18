const std = @import("std");
const w = @import("kokow");
const postgres = @import("postgres");

const Migration = w.database.Migration;
const migrations = [_]Migration{
    .{
        .version = 1,
        .name = "create_items",
        .up_sql = "CREATE TABLE IF NOT EXISTS kokow_items (id BIGSERIAL PRIMARY KEY, name TEXT NOT NULL CHECK (char_length(name) BETWEEN 1 AND 200), created_at TIMESTAMPTZ NOT NULL DEFAULT NOW())",
    },
    .{
        .version = 2,
        .name = "items_name_index",
        .up_sql = "CREATE INDEX IF NOT EXISTS kokow_items_name_idx ON kokow_items (name)",
    },
};

const Item = struct {
    id: i64,
    name: []const u8,
    created_at: []const u8,
};

fn databaseFrom(ctx: *w.Context) !*w.database.Database {
    return ctx.service(w.database.Database) orelse error.DatabaseUnavailable;
}

fn responseError(status: w.Status, message: []const u8) w.Response {
    return w.Response.text(message).withStatus(status);
}

fn textValue(row: []const w.database.Value, index: usize) ?[]const u8 {
    if (index >= row.len) return null;
    return switch (row[index]) {
        .text => |value| value,
        else => null,
    };
}

fn parseId(row: []const w.database.Value, index: usize) ?i64 {
    if (index >= row.len) return null;
    return switch (row[index]) {
        .integer => |value| value,
        .unsigned => |value| @intCast(value),
        .text => |value| std.fmt.parseInt(i64, value, 10) catch null,
        else => null,
    };
}

fn itemFromRow(row: []const w.database.Value) ?Item {
    return .{
        .id = parseId(row, 0) orelse return null,
        .name = textValue(row, 1) orelse return null,
        .created_at = textValue(row, 2) orelse return null,
    };
}

fn health(ctx: *w.Context) !w.Response {
    const database = databaseFrom(ctx) catch return responseError(.service_unavailable, "database unavailable");
    var result = database.queryWithOptions(.{ .timeout_ms = 1000, .io = ctx.io }, ctx.allocator, .{ .sql = "SELECT 1" }) catch
        return responseError(.service_unavailable, "database unhealthy");
    defer result.deinit();
    return w.Response.json(ctx.allocator, .{ .status = "ok", .database = "ok" });
}

fn listItems(ctx: *w.Context) !w.Response {
    const database = databaseFrom(ctx) catch return responseError(.service_unavailable, "database unavailable");
    var result = database.queryWithOptions(.{ .timeout_ms = 2000, .io = ctx.io }, ctx.allocator, .{
        .sql = "SELECT id, name, created_at::text FROM kokow_items ORDER BY id DESC LIMIT 100",
    }) catch return responseError(.service_unavailable, "database query failed");
    defer result.deinit();
    var items: std.ArrayList(Item) = .empty;
    defer items.deinit(ctx.allocator);
    for (result.rows.items) |row| try items.append(ctx.allocator, itemFromRow(row) orelse return responseError(.internal_server_error, "invalid database row"));
    return w.Response.json(ctx.allocator, items.items);
}

fn getItem(ctx: *w.Context) !w.Response {
    const database = databaseFrom(ctx) catch return responseError(.service_unavailable, "database unavailable");
    const id = std.fmt.parseInt(i64, ctx.param("id") orelse "", 10) catch return responseError(.bad_request, "invalid id");
    var result = database.queryWithOptions(.{ .timeout_ms = 2000, .io = ctx.io }, ctx.allocator, .{
        .sql = "SELECT id, name, created_at::text FROM kokow_items WHERE id = $1",
        .params = &.{.{ .integer = id }},
    }) catch return responseError(.service_unavailable, "database query failed");
    defer result.deinit();
    const row = result.row(0) orelse return responseError(.not_found, "item not found");
    return w.Response.json(ctx.allocator, itemFromRow(row) orelse return responseError(.internal_server_error, "invalid database row"));
}

fn createItem(ctx: *w.Context) !w.Response {
    const database = databaseFrom(ctx) catch return responseError(.service_unavailable, "database unavailable");
    const payload = ctx.request.parseJson(ctx.allocator, struct { name: []const u8 }) catch
        return responseError(.bad_request, "expected JSON {\"name\":\"...\"}");
    defer payload.deinit();
    if (payload.value.name.len == 0 or payload.value.name.len > 200) return responseError(.bad_request, "name must be 1..200 bytes");
    var result = database.queryWithOptions(.{ .timeout_ms = 2000, .io = ctx.io }, ctx.allocator, .{
        .sql = "INSERT INTO kokow_items (name) VALUES ($1) RETURNING id, name, created_at::text",
        .params = &.{.{ .text = payload.value.name }},
    }) catch return responseError(.service_unavailable, "database query failed");
    defer result.deinit();
    const row = result.row(0) orelse return responseError(.internal_server_error, "database returned no row");
    return (try w.Response.json(ctx.allocator, itemFromRow(row) orelse return responseError(.internal_server_error, "invalid database row")))
        .withStatus(.created);
}

fn deleteItem(ctx: *w.Context) !w.Response {
    const database = databaseFrom(ctx) catch return responseError(.service_unavailable, "database unavailable");
    const id = std.fmt.parseInt(i64, ctx.param("id") orelse "", 10) catch return responseError(.bad_request, "invalid id");
    const result = database.executeWithOptions(.{ .timeout_ms = 2000, .io = ctx.io }, .{
        .sql = "DELETE FROM kokow_items WHERE id = $1",
        .params = &.{.{ .integer = id }},
    }) catch return responseError(.service_unavailable, "database query failed");
    if (result.affected_rows == 0) return responseError(.not_found, "item not found");
    return .{ .status = .no_content };
}

const routes = [_]w.Route{
    .{ .method = .GET, .pattern = "/health", .handler = health, .operation_id = "health" },
    .{ .method = .GET, .pattern = "/api/items", .handler = listItems, .operation_id = "items.list" },
    .{ .method = .POST, .pattern = "/api/items", .handler = createItem, .operation_id = "items.create" },
    .{ .method = .GET, .pattern = "/api/items/:id", .handler = getItem, .operation_id = "items.get" },
    .{ .method = .DELETE, .pattern = "/api/items/:id", .handler = deleteItem, .operation_id = "items.delete" },
};

fn buildApplication(allocator: std.mem.Allocator, database: *w.database.Database) !w.Runtime {
    var builder = try w.ApplicationBuilder.init(allocator, .{
        .max_body_bytes = 4096,
        .max_workers = 8,
        .queue_capacity = 256,
    });
    errdefer builder.deinit();
    try database.install(&builder);
    for (routes) |route| try builder.addRoute(route);
    const runtime = try builder.build();
    builder.deinit();
    return runtime;
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const port: u16 = if (args.len > 1) try std.fmt.parseInt(u16, args[1], 10) else 8090;
    if (port == 0) return error.InvalidPort;
    const env_conninfo = if (args.len > 2) null else init.minimal.environ.getAlloc(init.gpa, "DATABASE_URL") catch return error.DatabaseUrlMissing;
    defer if (env_conninfo) |value| init.gpa.free(value);
    const conninfo = if (args.len > 2) args[2] else env_conninfo.?;
    var postgres_client = try postgres.Postgres.init(init.gpa, conninfo);
    defer postgres_client.deinit();
    var database = try w.database.Database.init(init.gpa, postgres_client.driver(), 1, 8);
    defer database.deinit() catch unreachable;
    var runtime = try buildApplication(init.gpa, &database);
    defer runtime.deinit() catch unreachable;
    try runtime.start();
    defer runtime.shutdown() catch {};
    _ = try database.migrate(&migrations);
    const address = try std.Io.net.IpAddress.parse("127.0.0.1", port);
    std.log.info("database-api listening on http://127.0.0.1:{d}", .{port});
    try w.server.serve(init.io, init.gpa, address, runtime.app, w.server.Options.fromConfig(runtime.config));
}

test "database api keeps migration versions ordered" {
    try std.testing.expectEqual(@as(u64, 1), migrations[0].version);
    try std.testing.expectEqual(@as(u64, 2), migrations[1].version);
}
