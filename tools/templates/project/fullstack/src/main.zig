const std = @import("std");
const w = @import("kokow");
const contract = @import("contract");
const mapping = @import("mapping");

fn health(_: ?contract.HealthInput) contract.HealthOutput {
    return .{ .status = "ok" };
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const port = if (args.len > 1) try std.fmt.parseInt(u16, args[1], 10) else 8080;
    var app = try w.Application.initWithOptions(init.gpa, .{ .port = port });
    defer app.deinit();
    try app.builder.addRoute(mapping.route(health));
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
