const std = @import("std");
const w = @import("kokow");
const health = @import("../routes/health.zig");

test "health route returns JSON over HTTP" {
    const app = try w.App.init(&.{.{ .method = .GET, .pattern = "/health", .handler = health.handle }}, &.{});
    var reader = std.Io.Reader.fixed("GET /health HTTP/1.1\r\nHost: localhost\r\n\r\n");
    var writer = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer writer.deinit();
    try w.server.handleOne(app, std.testing.allocator, &reader, &writer.writer, .{});
    try std.testing.expect(std.mem.find(u8, writer.written(), "200 OK") != null);
    try std.testing.expect(std.mem.find(u8, writer.written(), "\"status\":\"ok\"") != null);
}
