const std = @import("std");
const w = @import("kokow");
const model = @import("modules/tasks/model.zig");
const tasks = @import("modules/tasks/module.zig");

const static_handler = w.web.assets.handler(&.{
    .{ .path = "/", .content_type = "text/html; charset=utf-8", .bytes = @embedFile("web/index.html") },
    .{ .path = "/style.css", .content_type = "text/css; charset=utf-8", .bytes = @embedFile("web/style.css"), .cache = .revalidate },
    .{ .path = "/app.js", .content_type = "text/javascript; charset=utf-8", .bytes = @embedFile("taskboard-js"), .cache = .revalidate },
});
fn health(ctx: *w.Context) !w.Response {
    return w.Response.json(ctx.allocator, .{ .status = "ok", .framework = "KokoW" });
}
fn headers(ctx: *w.Context, next: w.Next) !w.Response {
    var response = try next.run(ctx);
    const defaults: []const w.Header = &.{
        .{ .name = "cache-control", .value = "no-store" },
        .{ .name = "x-content-type-options", .value = "nosniff" },
        .{ .name = "content-security-policy", .value = "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' data:; connect-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'self'" },
    };
    const combined = try ctx.allocator.alloc(w.Header, response.headers.len + defaults.len);
    @memcpy(combined[0..response.headers.len], response.headers);
    var count = response.headers.len;
    for (defaults) |header| {
        var exists = false;
        for (response.headers) |existing| {
            if (std.ascii.eqlIgnoreCase(existing.name, header.name)) exists = true;
        }
        if (!exists) {
            combined[count] = header;
            count += 1;
        }
    }
    response.headers = combined[0..count];
    return response;
}

fn buildApplication(allocator: std.mem.Allocator, state: *model.Store) !w.Runtime {
    var builder = try w.ApplicationBuilder.init(allocator, .{ .max_body_bytes = 4096, .read_timeout_ms = 5000, .write_timeout_ms = 5000, .shutdown_timeout_ms = 1000 });
    errdefer builder.deinit();
    try builder.provide(model.Store, state);
    try builder.addRoute(.{ .method = .GET, .pattern = "/", .handler = static_handler, .operation_id = "home" });
    try builder.addRoute(.{ .method = .GET, .pattern = "/style.css", .handler = static_handler, .operation_id = "css" });
    try builder.addRoute(.{ .method = .GET, .pattern = "/app.js", .handler = static_handler, .operation_id = "js" });
    try builder.addRoute(.{ .method = .GET, .pattern = "/health", .handler = health, .operation_id = "health" });
    try builder.use(headers);
    try builder.addModule(tasks.definition);
    const runtime = try builder.build();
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
    defer runtime.deinit() catch unreachable;
    try runtime.start();
    defer runtime.shutdown() catch {};
    std.log.info("Taskboard powered by KokoW at http://127.0.0.1:{d}", .{port});
    var controller = w.server.ShutdownController.init(init.io);
    var bridge = try w.runtime.signals.ProcessSignals.install(&controller);
    defer bridge.deinit();
    try w.server.serveWithShutdown(init.io, init.gpa, address, runtime.app, w.server.Options.fromConfig(runtime.config), &controller);
}

test "taskboard module dispatch creates, updates, lists and deletes tasks" {
    var state: model.Store = .{};
    var runtime = try buildApplication(std.testing.allocator, &state);
    defer runtime.deinit() catch unreachable;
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
