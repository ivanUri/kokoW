//! Wire-level HTTP/1 conformance cases kept outside implementation modules.
const std = @import("std");
const w = @import("kokow");

fn home(_: *w.Context) !w.Response {
    return w.Response.text("hello");
}

fn app() !w.App {
    return w.App.init(&.{
        .{ .method = .GET, .pattern = "/", .handler = home },
    }, &.{});
}

fn serve(raw: []const u8) ![]const u8 {
    const application = try app();
    var input = std.Io.Reader.fixed(raw);
    var output = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer output.deinit();
    try w.server.handleOne(application, std.testing.allocator, &input, &output.writer, .{});
    return try std.testing.allocator.dupe(u8, output.written());
}

test "HTTP/1.1 requires Host and emits self-delimited responses" {
    const valid = try serve("GET / HTTP/1.1\r\nHost: localhost\r\n\r\n");
    defer std.testing.allocator.free(valid);
    try std.testing.expect(std.mem.find(u8, valid, "200 OK") != null);
    try std.testing.expect(std.mem.find(u8, valid, "content-length: 5") != null);
    try std.testing.expect(std.mem.find(u8, valid, "\r\n\r\nhello") != null);

    const missing_host = try serve("GET / HTTP/1.1\r\n\r\n");
    defer std.testing.allocator.free(missing_host);
    try std.testing.expect(std.mem.find(u8, missing_host, "400 Bad Request") != null);
}

test "HEAD preserves GET metadata while suppressing the body" {
    const response = try serve("HEAD / HTTP/1.1\r\nHost: localhost\r\n\r\n");
    defer std.testing.allocator.free(response);
    try std.testing.expect(std.mem.find(u8, response, "200 OK") != null);
    try std.testing.expect(std.mem.find(u8, response, "content-length: 5") != null);
    try std.testing.expect(std.mem.find(u8, response, "\r\n\r\nhello") == null);
}
