//! Monotonic request deadline value. The transport owns clock access.
const std = @import("std");

pub const Deadline = struct {
    when: ?std.Io.Clock.Timestamp = null,

    pub fn none() Deadline {
        return .{};
    }

    pub fn fromMilliseconds(io: ?std.Io, timeout_ms: ?u64) Deadline {
        const milliseconds = timeout_ms orelse return .{};
        const actual_io = io orelse return .{};
        const duration: std.Io.Clock.Duration = .{
            .raw = .{ .nanoseconds = @intCast(milliseconds * std.time.ns_per_ms) },
            .clock = .awake,
        };
        return .{ .when = std.Io.Clock.Timestamp.fromNow(actual_io, duration) };
    }

    pub fn isExpired(self: Deadline, io: std.Io) bool {
        const when = self.when orelse return false;
        return std.Io.Clock.Timestamp.compare(when, .lte, std.Io.Clock.Timestamp.now(io, .awake));
    }

    pub fn check(self: Deadline, io: std.Io) !void {
        if (self.isExpired(io)) return error.Timeout;
    }
};

test "deadline without timeout is live" {
    const io = std.testing.io;
    try Deadline.none().check(io);
}
