//! Socket writes that keep their deadline on Linux, macOS and other POSIX
//! systems.
//!
//! `std.Io.Threaded` waits for the socket to become writable and then issues a
//! blocking `sendmsg`, which does not return until the whole buffer is queued.
//! A peer that stops reading therefore held the thread past any deadline. Here
//! every send is non-blocking and the waiting is done by `poll`.
const std = @import("std");
const posix = std.posix;

const max_buffers = 16;
/// How long one `poll` lasts. A shutdown wakes it, so this only bounds how
/// soon task cancellation is noticed.
const slice_ms = 50;

const Vectors = struct {
    items: [max_buffers]posix.iovec_const = undefined,
    len: usize = 0,

    fn add(self: *Vectors, bytes: []const u8) void {
        if (bytes.len == 0 or self.len == self.items.len) return;
        self.items[self.len] = .{ .base = bytes.ptr, .len = bytes.len };
        self.len += 1;
    }
};

/// Writes part of `header`, then `data` with its last slice repeated `splat`
/// times, and returns the number of bytes accepted. `timeout` is `.none` or a
/// deadline.
pub fn send(
    io: std.Io,
    handle: posix.socket_t,
    header: []const u8,
    data: []const []const u8,
    splat: usize,
    timeout: std.Io.Timeout,
) (std.Io.Operation.NetWrite.Error || std.Io.OperateTimeoutError)!usize {
    var vectors: Vectors = .{};
    vectors.add(header);
    for (data[0 .. data.len - 1]) |bytes| vectors.add(bytes);
    for (0..@min(splat, max_buffers)) |_| vectors.add(data[data.len - 1]);
    if (vectors.len == 0) return 0;

    var message: posix.msghdr_const = .{
        .name = null,
        .namelen = 0,
        .iov = &vectors.items,
        .iovlen = @intCast(vectors.len),
        .control = null,
        .controllen = 0,
        .flags = 0,
    };
    const flags = posix.MSG.NOSIGNAL | posix.MSG.DONTWAIT;

    while (true) {
        try io.checkCancel();
        const result = posix.system.sendmsg(handle, &message, flags);
        switch (posix.errno(result)) {
            .SUCCESS => return @intCast(result),
            .INTR => continue,
            .AGAIN => {},
            .CONNRESET => return error.ConnectionResetByPeer,
            .PIPE, .NOTCONN => return error.SocketUnconnected,
            .NOBUFS, .NOMEM => return error.SystemResources,
            .HOSTUNREACH => return error.HostUnreachable,
            .NETUNREACH => return error.NetworkUnreachable,
            .NETDOWN => return error.NetworkDown,
            else => return error.Unexpected,
        }

        var wait: i32 = slice_ms;
        switch (timeout) {
            .none => {},
            .duration => unreachable, // resolved by the caller
            .deadline => |deadline| {
                const left = deadline.durationFromNow(io).raw.toMilliseconds();
                if (left <= 0) return error.Timeout;
                wait = @intCast(@min(left, slice_ms));
            },
        }
        var descriptors = [_]posix.pollfd{.{ .fd = handle, .events = posix.POLL.OUT, .revents = 0 }};
        _ = posix.poll(&descriptors, wait) catch return error.SystemResources;
    }
}
