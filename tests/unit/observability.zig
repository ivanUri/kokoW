//! Unit coverage for the transport-neutral observability contracts.
const std = @import("std");
const w = @import("kokow");

test "structured request output escapes untrusted metadata and stays bounded" {
    var buffer: [512]u8 = undefined;
    const line = try w.observability.structured.formatRequest(&buffer, .{
        .request_id = "req-1",
        .method = "GET",
        .path = "/a\"b\n",
        .trace_id = "trace",
        .span_id = "span",
        .status = 200,
        .duration_ns = 42,
    });
    try std.testing.expectEqualStrings(
        "{\"type\":\"request\",\"request_id\":\"req-1\",\"method\":\"GET\",\"path\":\"/a\\\"b\\n\",\"trace_id\":\"trace\",\"span_id\":\"span\",\"status\":200,\"duration_ns\":42}\n",
        line,
    );
}

test "structured event output preserves level and message" {
    var buffer: [256]u8 = undefined;
    const line = try w.observability.structured.formatEvent(&buffer, .{
        .level = .warn,
        .name = "closed",
        .message = "client\tgone",
    });
    try std.testing.expectEqualStrings(
        "{\"type\":\"event\",\"level\":\"warn\",\"name\":\"closed\",\"message\":\"client\\tgone\"}\n",
        line,
    );
}

test "observability hooks emit structured request lines through a borrowed writer" {
    const State = struct {
        line: [512]u8 = undefined,
        length: usize = 0,

        fn write(context: *anyopaque, value: []const u8) void {
            const self: *@This() = @ptrCast(@alignCast(context));
            @memcpy(self.line[0..value.len], value);
            self.length = value.len;
        }
    };

    var state = State{};
    var hooks = w.ObservabilityHooks{ .structured = .{ .context = &state, .write = State.write } };
    hooks.record(.{
        .request_id = "req-2",
        .method = "POST",
        .path = "/items",
        .status = 201,
        .duration_ns = 9,
    });
    try std.testing.expectEqualStrings(
        "{\"type\":\"request\",\"request_id\":\"req-2\",\"method\":\"POST\",\"path\":\"/items\",\"trace_id\":\"\",\"span_id\":\"\",\"status\":201,\"duration_ns\":9}\n",
        state.line[0..state.length],
    );
}

test "structured formatting rejects an undersized buffer" {
    var buffer: [16]u8 = undefined;
    try std.testing.expectError(error.NoSpaceLeft, w.observability.structured.formatRequest(&buffer, .{
        .request_id = "req",
        .method = "GET",
        .path = "/items",
        .status = 200,
        .duration_ns = 1,
    }));
}
