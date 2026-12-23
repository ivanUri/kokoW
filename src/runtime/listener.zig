//! A listening TCP socket that no other server can share.
//!
//! Zig 0.17.1 cannot express this: on Windows it binds every listener in a
//! shareable mode, and elsewhere `reuse_address` also sets `SO_REUSEPORT`.
//! Accepting stays with `std.Io` (ADR-0068).
const std = @import("std");
const builtin = @import("builtin");
const net = std.Io.net;
const posix = std.posix;
const Threaded = std.Io.Threaded;

const is_windows = builtin.os.tag == .windows;

pub const Error = error{
    InvalidBacklog,
    AddressInUse,
    AccessDenied,
    AddressUnavailable,
    SystemResources,
    Unexpected,
};

/// The caller releases the result with `close`, not with `Server.deinit`.
pub fn listen(address: net.IpAddress) Error!net.Server {
    return listenWithBacklog(address, net.default_kernel_backlog);
}

/// Opens a listener with an explicit pending-connection budget. The default
/// wrapper preserves std.Io's platform default for callers that do not own a
/// runtime admission policy.
pub fn listenWithBacklog(address: net.IpAddress, kernel_backlog: u31) Error!net.Server {
    if (kernel_backlog == 0) return error.InvalidBacklog;
    var storage: Threaded.PosixAddress = undefined;
    const length = Threaded.addressToPosix(&address, &storage);
    const family = Threaded.posixAddressFamily(&address);
    const socket = if (is_windows)
        try windows.open(family, &storage, length, kernel_backlog)
    else
        try unix.open(family, &storage, length, kernel_backlog);
    const defaults: net.IpAddress.ListenOptions = .{};
    return .{
        .socket = .{ .handle = socket, .address = Threaded.addressFromPosix(&storage) },
        .options = if (net.Server.AcceptOptions != void) .{ .mode = defaults.mode, .protocol = defaults.protocol },
    };
}

pub fn close(io: std.Io, server: *net.Server) void {
    if (is_windows) {
        windows.release(server.socket.handle);
    } else server.socket.close(io);
    server.* = undefined;
}

const unix = struct {
    fn open(family: posix.sa_family_t, storage: *Threaded.PosixAddress, length: posix.socklen_t, kernel_backlog: u31) Error!posix.socket_t {
        const system = posix.system;
        const created = system.socket(family, posix.SOCK.STREAM, posix.IPPROTO.TCP);
        if (posix.errno(created) != .SUCCESS) return error.SystemResources;
        const socket: posix.socket_t = @intCast(created);
        errdefer _ = system.close(socket);
        if (posix.errno(system.fcntl(socket, posix.F.SETFD, @as(usize, posix.FD_CLOEXEC))) != .SUCCESS)
            return error.Unexpected;
        // Allows a restart while old connections are in TIME_WAIT, without
        // letting a second server share the port.
        const enabled: c_int = 1;
        if (posix.errno(system.setsockopt(socket, posix.SOL.SOCKET, posix.SO.REUSEADDR, std.mem.asBytes(&enabled), @sizeOf(c_int))) != .SUCCESS)
            return error.Unexpected;
        try check(system.bind(socket, &storage.any, length));
        try check(system.listen(socket, @intCast(kernel_backlog)));
        var actual = length;
        try check(system.getsockname(socket, &storage.any, &actual));
        return socket;
    }

    fn check(result: anytype) Error!void {
        return switch (posix.errno(result)) {
            .SUCCESS => {},
            .ADDRINUSE => error.AddressInUse,
            .ACCES, .PERM => error.AccessDenied,
            .ADDRNOTAVAIL => error.AddressUnavailable,
            else => error.Unexpected,
        };
    }
};

const windows = struct {
    const Socket = std.os.windows.HANDLE;
    const invalid: usize = std.math.maxInt(usize);
    const sol_socket: c_int = 0xffff;
    /// Winsock defines this as the complement of SO_REUSEADDR.
    const so_exclusive_address: c_int = ~@as(c_int, 4);
    const overlapped_no_inherit: u32 = 0x01 | 0x80;

    const ws2 = struct {
        pub extern "ws2_32" fn WSAStartup(version: u16, data: *anyopaque) callconv(.winapi) c_int;
        pub extern "ws2_32" fn WSACleanup() callconv(.winapi) c_int;
        pub extern "ws2_32" fn WSAGetLastError() callconv(.winapi) c_int;
        pub extern "ws2_32" fn WSASocketW(family: c_int, kind: c_int, protocol: c_int, info: ?*anyopaque, group: u32, flags: u32) callconv(.winapi) usize;
        pub extern "ws2_32" fn setsockopt(socket: usize, level: c_int, name: c_int, value: *const anyopaque, length: c_int) callconv(.winapi) c_int;
        pub extern "ws2_32" fn bind(socket: usize, address: *const anyopaque, length: c_int) callconv(.winapi) c_int;
        pub extern "ws2_32" fn listen(socket: usize, backlog: c_int) callconv(.winapi) c_int;
        pub extern "ws2_32" fn getsockname(socket: usize, address: *anyopaque, length: *c_int) callconv(.winapi) c_int;
        pub extern "ws2_32" fn closesocket(socket: usize) callconv(.winapi) c_int;
    };

    fn open(family: posix.sa_family_t, storage: *Threaded.PosixAddress, length: posix.socklen_t, kernel_backlog: u31) Error!Socket {
        // Larger than WSADATA on every architecture. Calls are reference
        // counted and paired with WSACleanup in `release`.
        var data: [1024]u8 align(8) = undefined;
        if (ws2.WSAStartup(0x0202, &data) != 0) return error.SystemResources;
        errdefer _ = ws2.WSACleanup();
        const socket = ws2.WSASocketW(family, 1, 6, null, 0, overlapped_no_inherit);
        if (socket == invalid) return error.SystemResources;
        errdefer _ = ws2.closesocket(socket);
        const enabled: c_int = 1;
        try check(ws2.setsockopt(socket, sol_socket, so_exclusive_address, &enabled, @sizeOf(c_int)));
        try check(ws2.bind(socket, &storage.any, @intCast(length)));
        try check(ws2.listen(socket, @intCast(kernel_backlog)));
        var actual: c_int = @intCast(length);
        try check(ws2.getsockname(socket, &storage.any, &actual));
        return @ptrFromInt(socket);
    }

    fn release(socket: Socket) void {
        _ = ws2.closesocket(@intFromPtr(socket));
        _ = ws2.WSACleanup();
    }

    fn check(result: c_int) Error!void {
        if (result == 0) return;
        return switch (ws2.WSAGetLastError()) {
            10048 => error.AddressInUse,
            // Also returned for ranges that Windows reserves.
            10013 => error.AccessDenied,
            10049 => error.AddressUnavailable,
            else => error.Unexpected,
        };
    }
};

test "a second listener cannot take a port in use" {
    const io = std.testing.io;
    var first = try listen(.{ .ip4 = .loopback(0) });
    defer close(io, &first);
    const address = first.socket.address;
    if (listen(address)) |value| {
        var second = value;
        close(io, &second);
        return error.PortWasShared;
    } else |err| try std.testing.expect(err == error.AddressInUse or err == error.AccessDenied);
    // Nor can a socket that asks to reuse it, as the previous releases did. On
    // Windows std prints a trace for that refusal, so it is not repeated here.
    if (is_windows) return;
    if (address.listen(io, .{ .reuse_address = true })) |value| {
        var second = value;
        second.deinit(io);
        return error.PortWasShared;
    } else |_| {}
}

test "a port can be bound again after serving a connection" {
    const io = std.testing.io;
    var first = try listen(.{ .ip4 = .loopback(0) });
    const address = first.socket.address;
    const client = try address.connect(io, .{ .mode = .stream });
    const accepted = try first.accept(io);
    // The server closing first is what leaves TIME_WAIT behind.
    accepted.close(io);
    client.close(io);
    close(io, &first);
    var second = try listen(address);
    close(io, &second);
}

test "listener supports IPv4 wildcard port zero" {
    const io = std.testing.io;
    var server = try listen(.{ .ip4 = .unspecified(0) });
    defer close(io, &server);
    try std.testing.expect(server.socket.address.getPort() != 0);
}

test "listener rejects an empty backlog" {
    try std.testing.expectError(error.InvalidBacklog, listenWithBacklog(.{ .ip4 = .loopback(0) }, 0));
}

test "listener supports IPv6 loopback when the host exposes it" {
    const io = std.testing.io;
    var server = listen(.{ .ip6 = .loopback(0) }) catch |err| switch (err) {
        error.AddressUnavailable, error.AccessDenied => return error.SkipZigTest,
        else => return err,
    };
    defer close(io, &server);
    try std.testing.expect(server.socket.address.getPort() != 0);

    const client = try server.socket.address.connect(io, .{ .mode = .stream });
    defer client.close(io);
    const accepted = try server.accept(io);
    accepted.close(io);
}
