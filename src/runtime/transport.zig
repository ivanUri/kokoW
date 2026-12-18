//! Transport-neutral request scope used by the HTTP adapter.
const std = @import("std");
const cancellation = @import("cancellation.zig");
const deadline = @import("deadline.zig");

pub const ConnectionState = enum {
    accepted,
    reading,
    dispatching,
    writing,
    closed,
};

pub const RequestScope = struct {
    allocator: std.mem.Allocator,
    io: ?std.Io,
    cancellation: cancellation.Token = .{},
    deadline: deadline.Deadline,
    write_deadline: deadline.Deadline,
    started: ?std.Io.Clock.Timestamp = null,
    state: ConnectionState = .accepted,

    pub fn init(
        allocator: std.mem.Allocator,
        io: ?std.Io,
        read_timeout_ms: ?u64,
        write_timeout_ms: ?u64,
    ) RequestScope {
        return .{
            .allocator = allocator,
            .io = io,
            .deadline = deadline.Deadline.fromMilliseconds(io, read_timeout_ms),
            .write_deadline = deadline.Deadline.fromMilliseconds(io, write_timeout_ms),
            .started = if (io) |actual_io| std.Io.Clock.Timestamp.now(actual_io, .awake) else null,
        };
    }

    pub fn begin(self: *RequestScope) !void {
        if (self.state != .accepted) return error.InvalidConnectionState;
        self.state = .reading;
        try self.check();
    }

    pub fn dispatch(self: *RequestScope) !void {
        if (self.state != .reading) return error.InvalidConnectionState;
        try self.check();
        self.state = .dispatching;
    }

    pub fn write(self: *RequestScope) !void {
        if (self.state != .dispatching) return error.InvalidConnectionState;
        try self.cancellation.check();
        if (self.write_deadline.when != null)
            try self.write_deadline.check(self.io orelse return error.DeadlineUnavailable);
        self.state = .writing;
    }

    pub fn close(self: *RequestScope) void {
        self.state = .closed;
    }

    pub fn cancel(self: *RequestScope) void {
        self.cancellation.cancel();
    }

    pub fn check(self: *const RequestScope) !void {
        try self.cancellation.check();
        if (self.deadline.when != null) try self.deadline.check(self.io orelse return error.DeadlineUnavailable);
    }
};

test "request scope has explicit transport states" {
    var scope = RequestScope.init(std.testing.allocator, std.testing.io, null, null);
    try scope.begin();
    try scope.dispatch();
    try scope.write();
    scope.close();
    try std.testing.expectEqual(ConnectionState.closed, scope.state);
}
