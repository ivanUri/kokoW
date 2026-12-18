const std = @import("std");
const w = @import("kokow");
const errors = @import("../../http/errors.zig");
const model = @import("model.zig");
const repository = @import("repository.zig");

fn databaseFrom(ctx: *w.Context) !repository.Repository {
    const database = ctx.service(w.database.Database) orelse return error.DatabaseUnavailable;
    return .{ .database = database };
}

pub fn health(ctx: *w.Context) !w.Response {
    const database = databaseFrom(ctx) catch return errors.text(.service_unavailable, "database unavailable");
    var result = database.database.queryWithOptions(.{ .timeout_ms = 1000, .io = ctx.io }, ctx.allocator, .{ .sql = "SELECT 1" }) catch
        return errors.text(.service_unavailable, "database unhealthy");
    defer result.deinit();
    return w.Response.json(ctx.allocator, .{ .status = "ok", .database = "ok" });
}

pub fn list(ctx: *w.Context) !w.Response {
    const items = databaseFrom(ctx) catch return errors.text(.service_unavailable, "database unavailable");
    var result = items.list(ctx) catch return errors.text(.service_unavailable, "database query failed");
    defer result.deinit();
    var values: std.ArrayList(model.Item) = .empty;
    defer values.deinit(ctx.allocator);
    for (result.rows.items) |row| try values.append(ctx.allocator, model.fromRow(row) orelse return errors.text(.internal_server_error, "invalid database row"));
    return w.Response.json(ctx.allocator, values.items);
}

pub fn get(ctx: *w.Context) !w.Response {
    const items = databaseFrom(ctx) catch return errors.text(.service_unavailable, "database unavailable");
    const id = std.fmt.parseInt(i64, ctx.param("id") orelse "", 10) catch return errors.text(.bad_request, "invalid id");
    var result = items.get(ctx, id) catch return errors.text(.service_unavailable, "database query failed");
    defer result.deinit();
    const row = result.row(0) orelse return errors.text(.not_found, "item not found");
    return w.Response.json(ctx.allocator, model.fromRow(row) orelse return errors.text(.internal_server_error, "invalid database row"));
}

pub fn create(ctx: *w.Context) !w.Response {
    const items = databaseFrom(ctx) catch return errors.text(.service_unavailable, "database unavailable");
    const payload = ctx.request.parseJson(ctx.allocator, struct { name: []const u8 }) catch
        return errors.text(.bad_request, "expected JSON {\"name\":\"...\"}");
    defer payload.deinit();
    if (payload.value.name.len == 0 or payload.value.name.len > 200) return errors.text(.bad_request, "name must be 1..200 bytes");
    var result = items.create(ctx, payload.value.name) catch return errors.text(.service_unavailable, "database query failed");
    defer result.deinit();
    const row = result.row(0) orelse return errors.text(.internal_server_error, "database returned no row");
    return (try w.Response.json(ctx.allocator, model.fromRow(row) orelse return errors.text(.internal_server_error, "invalid database row")))
        .withStatus(.created);
}

pub fn delete(ctx: *w.Context) !w.Response {
    const items = databaseFrom(ctx) catch return errors.text(.service_unavailable, "database unavailable");
    const id = std.fmt.parseInt(i64, ctx.param("id") orelse "", 10) catch return errors.text(.bad_request, "invalid id");
    const result = items.delete(ctx, id) catch return errors.text(.service_unavailable, "database query failed");
    if (result.affected_rows == 0) return errors.text(.not_found, "item not found");
    return .{ .status = .no_content };
}
