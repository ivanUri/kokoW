//! Server-Sent Events framing for a streaming response.
const std = @import("std");

pub const content_type = "text/event-stream";

pub const Event = struct {
    data: []const u8,
    event: ?[]const u8 = null,
    id: ?[]const u8 = null,
};

/// Writes one event and flushes it to the client. An error means the client is
/// gone; return it from the stream callback.
pub fn send(writer: *std.Io.Writer, message: Event) !void {
    for ([_]?[]const u8{ message.event, message.id }) |field| {
        if (std.mem.findAny(u8, field orelse continue, "\r\n") != null) return error.InvalidEvent;
    }
    if (message.event) |name| try writer.print("event: {s}\n", .{name});
    if (message.id) |id| try writer.print("id: {s}\n", .{id});
    // CR, LF and CRLF all end a line in this format, so each starts new data.
    var rest = message.data;
    while (true) {
        const end = std.mem.findAny(u8, rest, "\r\n") orelse break;
        try writer.print("data: {s}\n", .{rest[0..end]});
        const skip: usize = if (std.mem.startsWith(u8, rest[end..], "\r\n")) 2 else 1;
        rest = rest[end + skip ..];
    }
    try writer.print("data: {s}\n", .{rest});
    try writer.writeAll("\n");
    try writer.flush();
}

test "events split data lines and refuse injected fields" {
    var buffer: [128]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try send(&writer, .{ .event = "tick", .id = "1", .data = "a\r\nb" });
    try std.testing.expectEqualStrings("event: tick\nid: 1\ndata: a\ndata: b\n\n", writer.buffered());
    writer = .fixed(&buffer);
    try send(&writer, .{ .data = "hi\r\revent: admin" });
    try std.testing.expectEqualStrings("data: hi\ndata: \ndata: event: admin\n\n", writer.buffered());
    try std.testing.expectError(error.InvalidEvent, send(&writer, .{ .event = "a\ndata: x", .data = "" }));
}
