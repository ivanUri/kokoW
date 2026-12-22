//! Overlapped AFD reads and writes with a deadline, for Windows only.
//!
//! Zig 0.17.1's threaded backend has no timed TCP operation on Windows, and
//! shutting a socket down does not complete a receive that is already pending.
//! Each operation therefore gets its own event, so the calling thread can wait
//! with a bound and cancel the request itself (ADR-0067).
const std = @import("std");
const windows = std.os.windows;
const ntdll = windows.ntdll;

const max_buffers = 8;

pub const Error = error{
    Timeout,
    Canceled,
    ConnectionResetByPeer,
    ConnectionTimedOut,
    SystemResources,
    Unexpected,
};

pub fn receive(io: std.Io, handle: windows.HANDLE, data: []const []u8, deadline: std.Io.Timeout) Error!usize {
    var buffers: [max_buffers]windows.AFD.WSABUF(.@"var") = undefined;
    var len: u32 = 0;
    for (data) |bytes| {
        if (len == buffers.len) break;
        if (bytes.len == 0) continue;
        buffers[len] = .{ .buf = bytes.ptr, .len = std.math.lossyCast(u32, bytes.len) };
        len += 1;
    }
    const info: windows.AFD.RECV_INFO = .{
        .BufferArray = &buffers,
        .BufferCount = len,
        .AfdFlags = .{ .NO_FAST_IO = true, .OVERLAPPED = true },
        .TdiFlags = .{ .NORMAL = true },
    };
    return submit(io, handle, windows.IOCTL.AFD.RECEIVE, std.mem.asBytes(&info), deadline);
}

/// May accept fewer bytes than offered; the caller retries with the rest.
pub fn send(
    io: std.Io,
    handle: windows.HANDLE,
    header: []const u8,
    data: []const []const u8,
    splat: usize,
    deadline: std.Io.Timeout,
) Error!usize {
    var buffers: [max_buffers]windows.AFD.WSABUF(.@"const") = undefined;
    var len: u32 = 0;
    const Append = struct {
        fn one(list: *[max_buffers]windows.AFD.WSABUF(.@"const"), count: *u32, bytes: []const u8) void {
            if (bytes.len == 0 or count.* == list.len) return;
            list[count.*] = .{ .buf = bytes.ptr, .len = std.math.lossyCast(u32, bytes.len) };
            count.* += 1;
        }
    };
    Append.one(&buffers, &len, header);
    for (data[0 .. data.len - 1]) |bytes| Append.one(&buffers, &len, bytes);
    for (0..@min(splat, buffers.len)) |_| Append.one(&buffers, &len, data[data.len - 1]);
    const info: windows.AFD.SEND_INFO = .{
        .BufferArray = &buffers,
        .BufferCount = len,
        .AfdFlags = .{ .NO_FAST_IO = true, .OVERLAPPED = true },
        .TdiFlags = .{},
    };
    return submit(io, handle, windows.IOCTL.AFD.SEND, std.mem.asBytes(&info), deadline);
}

/// Cancels every operation pending on `handle`, whichever thread issued it.
pub fn cancelPending(handle: windows.HANDLE) void {
    var status: windows.IO_STATUS_BLOCK = undefined;
    // A null request means "all requests for this handle".
    _ = NtCancelIoFileEx(handle, null, &status);
}

/// The std declaration does not allow the null request pointer.
extern "ntdll" fn NtCancelIoFileEx(
    FileHandle: windows.HANDLE,
    IoRequestToCancel: ?*const windows.IO_STATUS_BLOCK,
    IoStatusBlock: *windows.IO_STATUS_BLOCK,
) callconv(.winapi) windows.NTSTATUS;

fn submit(
    io: std.Io,
    handle: windows.HANDLE,
    code: windows.CTL_CODE,
    input: []const u8,
    deadline: std.Io.Timeout,
) Error!usize {
    var event: windows.HANDLE = undefined;
    if (ntdll.NtCreateEvent(&event, .{ .MAXIMUM_ALLOWED = true }, null, .Notification, .FALSE) != .SUCCESS)
        return error.SystemResources;
    defer _ = ntdll.NtClose(event);

    var iosb: windows.IO_STATUS_BLOCK = undefined;
    switch (ntdll.NtDeviceIoControlFile(handle, event, null, null, &iosb, code, input.ptr, @intCast(input.len), null, 0)) {
        .SUCCESS, .PENDING => {},
        // Rejected at submission: the status block was never written.
        else => |status| return statusError(status),
    }

    var expired = false;
    while (true) {
        var relative: windows.LARGE_INTEGER = 0;
        const bound: ?*const windows.LARGE_INTEGER = switch (deadline) {
            .none => null,
            .deadline => |until| blk: {
                const nanoseconds = until.durationFromNow(io).raw.nanoseconds;
                // Negative means relative, in 100 ns units.
                relative = -std.math.lossyCast(windows.LARGE_INTEGER, @max(0, @divFloor(nanoseconds + 99, 100)));
                break :blk &relative;
            },
            .duration => unreachable,
        };
        switch (ntdll.NtWaitForSingleObject(event, .FALSE, bound)) {
            .SUCCESS => break,
            .TIMEOUT => {
                // The wait can end slightly early; only the clock decides.
                if (deadline.deadline.durationFromNow(io).raw.nanoseconds > 0) continue;
                expired = true;
                var cancel_status: windows.IO_STATUS_BLOCK = undefined;
                _ = ntdll.NtCancelIoFileEx(handle, &iosb, &cancel_status);
                // The kernel still owns `iosb` and the buffers until the
                // request completes, so returning earlier is not allowed.
                _ = ntdll.NtWaitForSingleObject(event, .FALSE, null);
                break;
            },
            else => unreachable,
        }
    }
    if (expired) return error.Timeout;
    return switch (iosb.u.Status) {
        .SUCCESS => iosb.Information,
        else => |status| statusError(status),
    };
}

fn statusError(status: windows.NTSTATUS) Error {
    return switch (status) {
        .CANCELLED => error.Canceled,
        .INSUFFICIENT_RESOURCES => error.SystemResources,
        .IO_TIMEOUT => error.ConnectionTimedOut,
        .CONNECTION_RESET, .CONNECTION_ABORTED, .REMOTE_DISCONNECT, .LOCAL_DISCONNECT, .PIPE_DISCONNECTED => error.ConnectionResetByPeer,
        else => error.Unexpected,
    };
}
