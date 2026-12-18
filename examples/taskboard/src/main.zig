const std = @import("std");
const w = @import("kokow");
const model = @import("modules/tasks/model.zig");
const tasks = @import("modules/tasks/module.zig");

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
fn headers(ctx: *w.Context, next: w.Next) !w.Response {
    var response = try next.run(ctx);
    response.headers = &.{
        .{ .name = "cache-control", .value = "no-store" },
        .{ .name = "x-content-type-options", .value = "nosniff" },
        .{ .name = "content-security-policy", .value = "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' data:; connect-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'self'" },
    };
    return response;
}

fn buildApplication(allocator: std.mem.Allocator, state: *model.Store) !w.Runtime {
    var builder = try w.ApplicationBuilder.init(allocator, .{ .max_body_bytes = 4096 });
    errdefer builder.deinit();
    try builder.provide(model.Store, state);
    try builder.addRoute(.{ .method = .GET, .pattern = "/", .handler = home, .operation_id = "home" });
    try builder.addRoute(.{ .method = .GET, .pattern = "/style.css", .handler = css, .operation_id = "css" });
    try builder.addRoute(.{ .method = .GET, .pattern = "/app.js", .handler = js, .operation_id = "js" });
    try builder.addRoute(.{ .method = .GET, .pattern = "/health", .handler = health, .operation_id = "health" });
    try builder.use(headers);
    try builder.addModule(tasks.definition);
    const runtime = builder.build() catch |err| {
        builder.deinit();
        return err;
    };
    builder.deinit();
    return runtime;
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const port = if (args.len > 1) try std.fmt.parseInt(u16, args[1], 10) else 8081;
    if (port == 0) return error.InvalidPort;
    const address = try std.Io.net.IpAddress.parse("127.0.0.1", port);
    var state: model.Store = .{};
    var runtime = try buildApplication(init.gpa, &state);
    defer runtime.deinit();
    try runtime.start();
    defer runtime.shutdown() catch {};
    std.log.info("Taskboard powered by KokoW at http://127.0.0.1:{d}", .{port});
    try w.server.serve(init.io, init.gpa, address, runtime.app, .{ .max_body_bytes = 4096 });
}

test "taskboard module dispatch creates, updates, lists and deletes tasks" {
    var state: model.Store = .{};
    var runtime = try buildApplication(std.testing.allocator, &state);
    defer runtime.deinit();
    try runtime.start();
    defer runtime.shutdown() catch unreachable;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const json: []const w.Header = &.{.{ .name = "content-type", .value = "application/json" }};
    try std.testing.expectEqual(w.Status.created, runtime.app.handle(a, try w.Request.init(.POST, "/api/tasks", json, "{\"title\":\"First\"}")).status);
    try std.testing.expectEqual(w.Status.ok, runtime.app.handle(a, try w.Request.init(.PATCH, "/api/tasks/1", json, "{\"done\":true}")).status);
    const result = runtime.app.handle(a, try w.Request.init(.GET, "/api/tasks", &.{}, ""));
    try std.testing.expectEqualStrings("[{\"id\":1,\"title\":\"First\",\"done\":true}]", result.body);
    try std.testing.expectEqual(w.Status.no_content, runtime.app.handle(a, try w.Request.init(.DELETE, "/api/tasks/1", &.{}, "")).status);
    try std.testing.expectEqualStrings("[]", runtime.app.handle(a, try w.Request.init(.GET, "/api/tasks", &.{}, "")).body);
}
