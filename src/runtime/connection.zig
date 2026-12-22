//! Owned HTTP connection transport adapter.
//!
//! `Connection` is the only owner of an accepted `std.Io.net.Stream` after
//! initialization. The caller transfers the stream and must not close or use
//! it separately. Reader/Writer adapters are borrowed views into the stable
//! Connection value; they are valid until `close` and must not outlive it.
const std = @import("std");
const socket = @import("socket.zig");

pub const header_buffer_bytes = 16 * 1024;
pub const write_buffer_bytes = 4096;
pub const Reader = socket.Socket.Reader;
pub const Writer = socket.Socket.Writer;

pub const Options = struct {
    read_timeout: std.Io.Timeout = .none,
    write_timeout: std.Io.Timeout = .none,
};

pub const Connection = struct {
    io: std.Io,
    owner: socket.Socket,
    read_storage: [header_buffer_bytes]u8 = undefined,
    write_storage: [write_buffer_bytes]u8 = undefined,

    /// Takes ownership of `stream`; the returned value must remain at a stable
    /// address until `close`. Initialization itself does not perform I/O.
    pub fn init(io: std.Io, stream: std.Io.net.Stream, options: Options) Connection {
        return .{
            .io = io,
            .owner = socket.Socket.init(io, stream, .{
                .read_timeout = options.read_timeout,
                .write_timeout = options.write_timeout,
            }),
        };
    }

    /// Returns a borrowed reader whose operations retain socket deadlines and
    /// cancellation semantics. Do not use it after `close` begins.
    pub fn reader(self: *Connection) socket.Socket.Reader {
        return self.owner.reader(&self.read_storage);
    }

    /// Returns a borrowed writer whose drain operations retain socket
    /// deadlines and cancellation semantics. A writer error is terminal for
    /// the connection because bytes may have been partially sent.
    pub fn writer(self: *Connection) socket.Socket.Writer {
        return self.owner.writer(&self.write_storage);
    }

    /// Bounds all following reads by one deadline; see `Socket`.
    pub fn armReadDeadline(self: *Connection) void {
        self.owner.armReadDeadline();
    }

    pub fn disarmReadDeadline(self: *Connection) void {
        self.owner.disarmReadDeadline();
    }

    pub fn cancel(self: *Connection) void {
        self.owner.cancel();
    }

    pub fn isCanceled(self: *const Connection) bool {
        return self.owner.isCanceled();
    }

    /// Idempotently shuts down and closes the owned stream after in-flight
    /// operations complete. Callers retain the Connection value but must not
    /// obtain new readers/writers after this method starts.
    pub fn close(self: *Connection) void {
        self.owner.close();
    }
};

pub fn timeoutFromMilliseconds(timeout_ms: ?u64) std.Io.Timeout {
    const milliseconds = timeout_ms orelse return .none;
    return .{ .duration = .{
        .raw = .{ .nanoseconds = @intCast(milliseconds * std.time.ns_per_ms) },
        .clock = .awake,
    } };
}

test "connection timeout conversion preserves an absent timeout" {
    try std.testing.expectEqual(std.Io.Timeout.none, timeoutFromMilliseconds(null));
    const timeout = timeoutFromMilliseconds(5);
    try std.testing.expect(timeout.duration.raw.nanoseconds == 5 * std.time.ns_per_ms);
}
