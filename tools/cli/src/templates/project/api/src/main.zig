const std = @import("std");
const w = @import("kokow");
const contract = @import("contract");
const mapping = @import("mapping");

fn health(_: ?contract.HealthInput) contract.HealthOutput {
    return .{ .status = "ok" };
}

fn hello(ctx: *w.Context) !w.Response {
    return w.Response.json(ctx.allocator, .{ .message = "hello from KokoW" });
}

fn echo(ctx: *w.Context) !w.Response {
    const input = ctx.request.parseJson(ctx.allocator, struct { message: []const u8 }) catch
        return w.Response.text("invalid JSON").withStatus(.bad_request);
    defer input.deinit();
    return w.Response.json(ctx.allocator, input.value);
}

pub fn main(init: std.process.Init) !void {
    var app = try w.Application.init(init.gpa);
    defer app.deinit();
    try app.builder.addRoute(mapping.route(health));
    try app.get("/hello", hello);
    try app.post("/echo", echo);
    try app.run(init);
}

test "generated health route responds using the IDL contract" {
    const route = mapping.route(health);
    const app = try w.App.init(&.{route}, &.{});
    var reader = std.Io.Reader.fixed("GET /health HTTP/1.1\r\nHost: localhost\r\n\r\n");
    var writer = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer writer.deinit();
    try w.server.handleOne(app, std.testing.allocator, &reader, &writer.writer, .{});
    try std.testing.expect(std.mem.find(u8, writer.written(), "200 OK") != null);
    try std.testing.expect(std.mem.find(u8, writer.written(), "\"status\":\"ok\"") != null);
}
