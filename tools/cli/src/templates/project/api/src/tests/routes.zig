const std = @import("std");
const w = @import("kokow");
const health = @import("../routes/health.zig");

test "health route returns JSON over HTTP" {
    const app = try w.App.init(&.{health.route}, &.{});
    var reader = std.Io.Reader.fixed("GET /health HTTP/1.1\r\nHost: localhost\r\n\r\n");
    var writer = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer writer.deinit();
    try w.server.handleOne(app, std.testing.allocator, &reader, &writer.writer, .{});
    try std.testing.expect(std.mem.find(u8, writer.written(), "200 OK") != null);
    try std.testing.expect(std.mem.find(u8, writer.written(), "\"status\":\"ok\"") != null);
}

test "OpenAPI document is exposed as a generated artifact" {
    var app = try @import("../app.zig").create(std.testing.allocator, 8080);
    defer app.deinit();
    var runtime = try app.build();
    defer runtime.deinit() catch unreachable;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const request = try w.Request.init(.GET, "/openapi.json", &.{}, "");
    const response = runtime.app.handle(arena.allocator(), request);
    try std.testing.expectEqual(w.Status.ok, response.status);
    try std.testing.expect(std.mem.find(u8, response.body, "HealthService API") != null);
}
