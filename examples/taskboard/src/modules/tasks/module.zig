//! Taskboard's task module: business state is injected, HTTP mapping stays here.
const std = @import("std");
const w = @import("kokow");
const model = @import("model.zig");

fn failure(ctx: *w.Context, status: w.Status, message: []const u8) !w.Response {
    return (try w.Response.json(ctx.allocator, .{ .@"error" = message })).withStatus(status);
}

fn isJson(ctx: *w.Context) bool {
    const value = ctx.request.header("content-type") orelse return false;
    const media_type = value[0 .. std.mem.findScalar(u8, value, ';') orelse value.len];
    return std.ascii.eqlIgnoreCase(std.mem.trim(u8, media_type, " \t"), "application/json");
}

fn store(ctx: *w.Context) !*model.Store {
    return ctx.service(model.Store) orelse error.MissingTaskStore;
}

fn list(ctx: *w.Context) !w.Response {
    const state = try store(ctx);
    const views = try ctx.allocator.alloc(model.View, state.len);
    for (state.items[0..state.len], views) |*task, *view| view.* = task.view();
    return w.Response.json(ctx.allocator, views);
}

fn create(ctx: *w.Context) !w.Response {
    if (!isJson(ctx)) return failure(ctx, .unsupported_media_type, "Expected application/json");
    const payload = ctx.request.parseJson(ctx.allocator, struct { title: []const u8 }) catch
        return failure(ctx, .bad_request, "Invalid task payload");
    defer payload.deinit();
    const state = try store(ctx);
    const task = state.create(payload.value.title) catch |err| switch (err) {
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
    const state = try store(ctx);
    const task = state.find(id) orelse return failure(ctx, .not_found, "Task not found");
    task.done = payload.value.done;
    return w.Response.json(ctx.allocator, task.view());
}

fn remove(ctx: *w.Context) !w.Response {
    const id = taskId(ctx) orelse return failure(ctx, .bad_request, "Invalid task ID");
    const state = try store(ctx);
    if (!state.remove(id)) return failure(ctx, .not_found, "Task not found");
    return .{ .status = .no_content };
}

pub fn configure(raw: *anyopaque) !void {
    const builder: *w.ApplicationBuilder = @ptrCast(@alignCast(raw));
    if (builder.resolve(model.Store) == null) return error.MissingTaskStore;
    const api = comptime w.group("/api", &.{});
    try builder.addRoute(api.route(.GET, "/tasks", list, "listTasks"));
    try builder.addRoute(api.route(.POST, "/tasks", create, "createTask"));
    const task = comptime api.nested("/tasks", &.{});
    try builder.addRoute(task.route(.PATCH, "/:id", update, "updateTask"));
    try builder.addRoute(task.route(.DELETE, "/:id", remove, "deleteTask"));
}

pub const definition = w.Module{
    .name = "tasks",
    .configure = configure,
};
