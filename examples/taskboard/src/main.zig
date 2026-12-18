const std = @import("std");
const w = @import("kokow");
const model = @import("store.zig");
var store: model.Store = .{};

fn home(_: *w.Context) !w.Response {
    return w.Response.html(@embedFile("web/index.html"));
}
fn css(_: *w.Context) !w.Response {
    return .{ .body = @embedFile("web/style.css"), .content_type = "text/css; charset=utf-8" };
}
fn js(_: *w.Context) !w.Response {
    return .{ .body = @embedFile("taskboard-js"), .content_type = "text/javascript; charset=utf-8" };
}
fn health(ctx: *w.Context) !w.Response {
    return w.Response.json(ctx.allocator, .{ .status = "ok", .framework = "KokoW" });
}
fn failure(ctx: *w.Context, status: w.Status, message: []const u8) !w.Response {
    return (try w.Response.json(ctx.allocator, .{ .@"error" = message })).withStatus(status);
}
fn isJson(ctx: *w.Context) bool {
    const value = ctx.request.header("content-type") orelse return false;
    const media_type = value[0 .. std.mem.findScalar(u8, value, ';') orelse value.len];
    return std.ascii.eqlIgnoreCase(std.mem.trim(u8, media_type, " \t"), "application/json");
}
fn list(ctx: *w.Context) !w.Response {
    const views = try ctx.allocator.alloc(model.View, store.len);
    for (store.items[0..store.len], views) |*task, *view| view.* = task.view();
    return w.Response.json(ctx.allocator, views);
}
fn create(ctx: *w.Context) !w.Response {
    if (!isJson(ctx)) return failure(ctx, .unsupported_media_type, "Expected application/json");
    const payload = ctx.request.parseJson(ctx.allocator, struct { title: []const u8 }) catch
        return failure(ctx, .bad_request, "Invalid task payload");
    defer payload.deinit();
    const task = store.create(payload.value.title) catch |err| switch (err) {
        error.InvalidTitle => return failure(ctx, .bad_request, "Title must contain 1–200 UTF-8 bytes and no control characters"),
        error.Capacity => return failure(ctx, .conflict, "Task limit reached"),
    };
    return (try w.Response.json(ctx.allocator, task.view())).withStatus(.created);
}
fn taskId(ctx: *w.Context) ?u32 {
    const value = ctx.param("id") orelse return null;
    if (value.len == 0 or value.len > 10) return null;
    for (value) |c| if (c < '0' or c > '9') return null;
    return std.fmt.parseInt(u32, value, 10) catch null;
}
fn update(ctx: *w.Context) !w.Response {
    if (!isJson(ctx)) return failure(ctx, .unsupported_media_type, "Expected application/json");
    const id = taskId(ctx) orelse return failure(ctx, .bad_request, "Invalid task ID");
    const payload = ctx.request.parseJson(ctx.allocator, struct { done: bool }) catch
        return failure(ctx, .bad_request, "Invalid status payload");
    defer payload.deinit();
    const task = store.find(id) orelse return failure(ctx, .not_found, "Task not found");
    task.done = payload.value.done;
    return w.Response.json(ctx.allocator, task.view());
}
fn remove(ctx: *w.Context) !w.Response {
    const id = taskId(ctx) orelse return failure(ctx, .bad_request, "Invalid task ID");
    if (!store.remove(id)) return failure(ctx, .not_found, "Task not found");
    return .{ .status = .no_content };
}
fn headers(ctx: *w.Context, next: w.Next) !w.Response {
    var response = try next.run(ctx);
    response.headers = &.{
        .{ .name = "cache-control", .value = "no-store" },
        .{ .name = "x-content-type-options", .value = "nosniff" },
        .{ .name = "content-security-policy", .value = "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' data:; connect-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'self'" },
    };
    return response;
}
const routes = [_]w.Route{
    .{ .method = .GET, .pattern = "/", .handler = home, .operation_id = "home" },
    .{ .method = .GET, .pattern = "/style.css", .handler = css, .operation_id = "css" },
    .{ .method = .GET, .pattern = "/app.js", .handler = js, .operation_id = "js" },
    .{ .method = .GET, .pattern = "/health", .handler = health, .operation_id = "health" },
    .{ .method = .GET, .pattern = "/api/tasks", .handler = list, .operation_id = "listTasks" },
    .{ .method = .POST, .pattern = "/api/tasks", .handler = create, .operation_id = "createTask" },
    .{ .method = .PATCH, .pattern = "/api/tasks/:id", .handler = update, .operation_id = "updateTask" },
    .{ .method = .DELETE, .pattern = "/api/tasks/:id", .handler = remove, .operation_id = "deleteTask" },
};
const middleware = [_]w.Middleware{headers};

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const port = if (args.len > 1) try std.fmt.parseInt(u16, args[1], 10) else 8081;
    if (port == 0) return error.InvalidPort;
    const address = try std.Io.net.IpAddress.parse("127.0.0.1", port);
    const app = try w.App.init(&routes, &middleware);
    std.log.info("Taskboard powered by KokoW at http://127.0.0.1:{d}", .{port});
    try w.server.serve(init.io, init.gpa, address, app, .{ .max_body_bytes = 4096 });
}

test "real framework dispatch creates, updates, lists and deletes tasks" {
    store = .{};
    defer store = .{};
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const app = try w.App.init(&routes, &middleware);
    const json: []const w.Header = &.{.{ .name = "content-type", .value = "application/json" }};
    try std.testing.expectEqual(w.Status.created, app.handle(a, try w.Request.init(.POST, "/api/tasks", json, "{\"title\":\"First\"}")).status);
    try std.testing.expectEqual(w.Status.ok, app.handle(a, try w.Request.init(.PATCH, "/api/tasks/1", json, "{\"done\":true}")).status);
    const result = app.handle(a, try w.Request.init(.GET, "/api/tasks", &.{}, ""));
    try std.testing.expectEqualStrings("[{\"id\":1,\"title\":\"First\",\"done\":true}]", result.body);
    try std.testing.expectEqual(w.Status.no_content, app.handle(a, try w.Request.init(.DELETE, "/api/tasks/1", &.{}, "")).status);
    try std.testing.expectEqualStrings("[]", app.handle(a, try w.Request.init(.GET, "/api/tasks", &.{}, "")).body);
    try std.testing.expectEqual(w.Status.unsupported_media_type, app.handle(a, try w.Request.init(.POST, "/api/tasks", &.{}, "{}")).status);
}
