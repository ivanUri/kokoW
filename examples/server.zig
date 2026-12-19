const std = @import("std");
const w = @import("kokow");

fn home(_: *w.Context) !w.Response {
    return w.Response.html(
        "<!doctype html><title>KokoW</title><h1>KokoW</h1><p>Native Zig web framework foundation.</p>",
    );
}
fn health(ctx: *w.Context) !w.Response {
    return w.Response.json(ctx.allocator, .{ .status = "ok" });
}
fn hello(ctx: *w.Context) !w.Response {
    return w.Response.json(ctx.allocator, .{ .hello = ctx.param("name").? });
}
fn echo(ctx: *w.Context) !w.Response {
    const payload = ctx.request.parseJson(ctx.allocator, struct { message: []const u8 }) catch
        return w.Response.text("Invalid JSON").withStatus(.bad_request);
    defer payload.deinit();
    return w.Response.json(ctx.allocator, payload.value);
}

const routes = [_]w.Route{
    .{ .method = .GET, .pattern = "/", .handler = home, .operation_id = "home" },
    .{ .method = .GET, .pattern = "/health", .handler = health, .operation_id = "health" },
    .{ .method = .GET, .pattern = "/hello/:name", .handler = hello, .operation_id = "hello" },
    .{ .method = .POST, .pattern = "/echo", .handler = echo, .operation_id = "echo" },
};

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const port: u16 = if (args.len > 1) try std.fmt.parseInt(u16, args[1], 10) else 8080;
    if (port == 0) return error.InvalidPort;
    const address = try std.Io.net.IpAddress.parse("127.0.0.1", port);
    const app = try w.App.init(&routes, &.{});
    std.log.info("KokoW demo (development only) at http://127.0.0.1:{d}", .{port});
    var controller = w.server.ShutdownController.init(init.io);
    var bridge = try w.runtime.signals.ProcessSignals.install(&controller);
    defer bridge.deinit();
    try w.server.serveWithShutdown(init.io, init.gpa, address, app, .{ .request_timeout_ms = 5000, .write_timeout_ms = 5000, .shutdown_timeout_ms = 1000 }, &controller);
}
