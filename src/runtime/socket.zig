const std = @import("std");
const builtin = @import("builtin");
const windows_io = @import("socket_windows.zig");
const posix_io = @import("socket_posix.zig");

const is_windows = builtin.os.tag == .windows;

/// Deadline-aware and cancellation-aware ownership for one
/// `std.Io.net.Stream`.
///
/// Passing a stream to `init` transfers responsibility for its handle to the
/// returned Socket. Callers must not close or otherwise use the original
/// stream afterwards. `close` is idempotent and waits for in-flight
/// operations and cancellation interrupts before closing the handle.
/// Zig does not enforce move-only values, so keep this value at one stable
/// address and use it through pointers after initialization.
///
/// Reads use the I/O backend on POSIX, where socket shutdown also wakes a
/// canceled operation. Writes go through `socket_posix.zig`, because the
/// backend's write can block past its deadline. On Windows shutdown leaves a
/// pending receive blocked, so reads and writes are issued by
/// `socket_windows.zig`, which waits with the deadline and cancels the request
/// itself.
pub const Socket = struct {
    pub const State = enum { open, closing, closed };

    pub const Options = struct {
        /// A duration is relative to each operation. Use `.deadline` for one
        /// absolute timestamp shared by multiple operations.
        read_timeout: std.Io.Timeout = .none,
        write_timeout: std.Io.Timeout = .none,
    };

    pub const ReadError = std.Io.Operation.NetRead.Error ||
        std.Io.OperateTimeoutError ||
        error{ Closed, ConcurrentRead };

    pub const WriteError = std.Io.Operation.NetWrite.Error ||
        std.Io.OperateTimeoutError ||
        error{ Closed, ConcurrentWrite, EmptyWrite };

    io: std.Io,
    stream: std.Io.net.Stream,
    options: Options,
    gate: std.Io.Mutex = .init,
    changed: std.Io.Condition = .init,
    state: State = .open,
    active_operations: usize = 0,
    active_controls: usize = 0,
    read_active: std.atomic.Value(bool) = .init(false),
    write_active: std.atomic.Value(bool) = .init(false),
    canceled: std.atomic.Value(bool) = .init(false),
    timed_out: std.atomic.Value(bool) = .init(false),
    /// Absolute bound shared by several reads. Owned by the reading thread.
    read_deadline: std.Io.Timeout = .none,

    pub fn init(io: std.Io, stream: std.Io.net.Stream, options: Options) Socket {
        return .{ .io = io, .stream = stream, .options = options };
    }

    /// Turns the configured read timeout into one absolute deadline shared by
    /// every read until `disarmReadDeadline`, so a peer cannot extend it by
    /// sending a few bytes at a time. Call only from the reading thread.
    pub fn armReadDeadline(self: *Socket) void {
        self.read_deadline = self.options.read_timeout.toDeadline(self.io);
    }

    /// Restores the per-operation read timeout.
    pub fn disarmReadDeadline(self: *Socket) void {
        self.read_deadline = .none;
    }

    /// Performs one low-level read. One read may be active at a time; one read
    /// and one write may run concurrently.
    pub fn read(self: *Socket, data: [][]u8) ReadError!usize {
        self.beginOperation(.read) catch |err| switch (err) {
            error.ConcurrentWrite => unreachable,
            error.Closed => return error.Closed,
            error.ConcurrentRead => return error.ConcurrentRead,
            error.Canceled => return error.Canceled,
        };
        defer self.endOperation(.read);
        if (self.timed_out.load(.acquire)) return error.Timeout;

        const configured = if (self.read_deadline != .none) self.read_deadline else self.options.read_timeout;
        const timeout = prepareTimeout(self.io, configured) catch |err|
            return self.normalizeReadError(err);
        const length = self.receive(data, timeout) catch |err| {
            return self.normalizeReadError(err);
        };
        if (self.canceled.load(.acquire)) return error.Canceled;
        if (self.isClosing()) return error.Closed;
        if (self.timed_out.load(.acquire)) return error.Timeout;
        return length;
    }

    /// Performs one low-level write. `data` must contain at least one slice,
    /// matching the invariant required by Zig's `net_write` operation.
    pub fn write(
        self: *Socket,
        header: []const u8,
        data: []const []const u8,
        splat: usize,
    ) WriteError!usize {
        if (data.len == 0) return error.EmptyWrite;
        self.beginOperation(.write) catch |err| switch (err) {
            error.ConcurrentRead => unreachable,
            error.Closed => return error.Closed,
            error.Canceled => return error.Canceled,
            error.ConcurrentWrite => return error.ConcurrentWrite,
        };
        defer self.endOperation(.write);
        if (self.timed_out.load(.acquire)) return error.Timeout;

        const timeout = prepareTimeout(self.io, self.options.write_timeout) catch |err|
            return self.normalizeWriteError(err);
        const written = self.send(header, data, splat, timeout) catch |err| {
            return self.normalizeWriteError(err);
        };
        if (self.canceled.load(.acquire)) return error.Canceled;
        if (self.isClosing()) return error.Closed;
        if (self.timed_out.load(.acquire)) return error.Timeout;
        return written;
    }

    fn receive(self: *Socket, data: [][]u8, timeout: std.Io.Timeout) ReadError!usize {
        if (is_windows) return windows_io.receive(self.io, self.stream.socket.handle, data, timeout) catch |err| {
            if (err == error.Timeout) self.retireExpired();
            return err;
        };
        const result = self.operateUntil(.{ .net_read = .{
            .socket_handle = self.stream.socket.handle,
            .data = data,
        } }, timeout) catch |err| {
            if (err == error.Timeout) self.retireExpired();
            return err;
        };
        return (try result.net_read).data_len;
    }

    fn send(self: *Socket, header: []const u8, data: []const []const u8, splat: usize, timeout: std.Io.Timeout) WriteError!usize {
        if (is_windows) return windows_io.send(self.io, self.stream.socket.handle, header, data, splat, timeout) catch |err| {
            if (err == error.Timeout) self.retireExpired();
            return err;
        };
        return posix_io.send(self.io, self.stream.socket.handle, header, data, splat, timeout) catch |err| {
            if (err == error.Timeout) self.retireExpired();
            return err;
        };
    }

    /// Expiry is terminal: the owner must not reuse a stream on which an
    /// operation may have accepted only part of a message.
    fn retireExpired(self: *Socket) void {
        if (!self.timed_out.swap(true, .acq_rel))
            self.stream.shutdown(self.io, .both) catch {};
    }

    fn operateUntil(self: *Socket, operation: std.Io.Operation, timeout: std.Io.Timeout) std.Io.OperateTimeoutError!std.Io.Operation.Result {
        // Keep ownership of pending backend operations until they are canceled
        // and joined, even on timeout. Their buffers live on the caller's stack.
        if (timeout == .none) return self.io.operate(operation);
        var storage: [1]std.Io.Operation.Storage = undefined;
        var batch: std.Io.Batch = .init(&storage);
        defer batch.cancel(self.io);
        batch.addAt(0, operation);
        try batch.awaitConcurrent(self.io, timeout);
        return batch.next().?.result;
    }

    /// Wakes blocked operations in both directions.
    fn interrupt(self: *Socket) void {
        self.stream.shutdown(self.io, .both) catch {};
        // Shutdown first: an operation submitted between the two calls fails at
        // once, and one submitted earlier is canceled here.
        if (is_windows) windows_io.cancelPending(self.stream.socket.handle);
    }

    pub fn writeBytes(self: *Socket, bytes: []const u8) WriteError!usize {
        const data: [1][]const u8 = .{bytes};
        return self.write(&.{}, &data, 1);
    }

    /// Requests cancellation and interrupts a currently blocked operation by
    /// shutting down both socket directions. Repeated calls are harmless.
    /// Cross-thread calls require an Io backend that supports concurrent
    /// network operations; the standard Threaded and io_uring backends do.
    pub fn cancel(self: *Socket) void {
        if (!self.beginControl()) return;
        defer self.endControl();
        if (self.canceled.swap(true, .acq_rel)) return;
        // Cancellation terminates the connection, rather than merely canceling
        // one direction.
        self.interrupt();
    }

    /// Shuts down, waits for all users, and closes the owned handle exactly
    /// once. A racing close waits until this call has finished closing.
    pub fn close(self: *Socket) void {
        self.gate.lockUncancelable(self.io);
        switch (self.state) {
            .closed => {
                self.gate.unlock(self.io);
                return;
            },
            .closing => {
                while (self.state != .closed) self.changed.waitUncancelable(self.io, &self.gate);
                self.gate.unlock(self.io);
                return;
            },
            .open => self.state = .closing,
        }
        self.gate.unlock(self.io);

        // Keep a control reference so cancel() cannot race the final close.
        self.gate.lockUncancelable(self.io);
        self.active_controls += 1;
        self.gate.unlock(self.io);
        self.interrupt();
        self.gate.lockUncancelable(self.io);
        self.active_controls -= 1;
        self.changed.broadcast(self.io);

        while (self.active_operations != 0 or self.active_controls != 0) {
            self.changed.waitUncancelable(self.io, &self.gate);
        }
        self.stream.close(self.io);
        self.state = .closed;
        self.changed.broadcast(self.io);
        self.gate.unlock(self.io);
    }

    pub fn stateOf(self: *Socket) State {
        self.gate.lockUncancelable(self.io);
        defer self.gate.unlock(self.io);
        return self.state;
    }

    pub fn isCanceled(self: *const Socket) bool {
        return self.canceled.load(.acquire);
    }

    /// Read-only coordination signal for adapters/tests. It exposes no handle.
    pub fn isReadActive(self: *const Socket) bool {
        return self.read_active.load(.acquire);
    }

    /// Read-only coordination signal for adapters/tests. It exposes no handle.
    pub fn isWriteActive(self: *const Socket) bool {
        return self.write_active.load(.acquire);
    }

    /// Adapter used by std.http.Server. The adapter preserves the socket's
    /// per-operation timeout and cancellation behavior instead of falling
    /// back to std.Io.net.Stream.reader, whose vtable uses unbounded I/O.
    pub const Reader = struct {
        socket: *Socket,
        interface: std.Io.Reader,
        last_error: ?ReadError = null,

        pub fn init(socket: *Socket, buffer: []u8) Reader {
            return .{
                .socket = socket,
                .interface = .{
                    .vtable = &.{ .stream = stream, .readVec = readVec },
                    .buffer = buffer,
                    .seek = 0,
                    .end = 0,
                },
            };
        }

        fn stream(io_reader: *std.Io.Reader, io_writer: *std.Io.Writer, limit: std.Io.Limit) std.Io.Reader.StreamError!usize {
            const destination = limit.slice(try io_writer.writableSliceGreedy(1));
            var data: [1][]u8 = .{destination};
            const n = try readVec(io_reader, &data);
            io_writer.advance(n);
            return n;
        }

        fn readVec(io_reader: *std.Io.Reader, data: [][]u8) std.Io.Reader.Error!usize {
            const adapter: *Reader = @alignCast(@fieldParentPtr("interface", io_reader));
            var vectors: [8][]u8 = undefined;
            const count, const data_size = try io_reader.writableVector(&vectors, data);
            const n = adapter.socket.read(vectors[0..count]) catch |err| {
                adapter.last_error = err;
                return switch (err) {
                    error.Closed => error.EndOfStream,
                    else => error.ReadFailed,
                };
            };
            if (n == 0) return error.EndOfStream;
            if (n > data_size) {
                io_reader.end += n - data_size;
                return data_size;
            }
            return n;
        }
    };

    pub const Writer = struct {
        socket: *Socket,
        interface: std.Io.Writer,
        last_error: ?WriteError = null,

        pub fn init(socket: *Socket, buffer: []u8) Writer {
            return .{
                .socket = socket,
                .interface = .{
                    .vtable = &.{ .drain = drain },
                    .buffer = buffer,
                },
            };
        }

        fn drain(io_writer: *std.Io.Writer, data: []const []const u8, splat: usize) std.Io.Writer.Error!usize {
            const adapter: *Writer = @alignCast(@fieldParentPtr("interface", io_writer));
            const n = adapter.socket.write(io_writer.buffered(), data, splat) catch |err| {
                adapter.last_error = err;
                return error.WriteFailed;
            };
            return io_writer.consume(n);
        }
    };

    pub fn reader(self: *Socket, buffer: []u8) Reader {
        return .init(self, buffer);
    }

    pub fn writer(self: *Socket, buffer: []u8) Writer {
        return .init(self, buffer);
    }

    const Kind = enum { read, write };

    fn beginOperation(self: *Socket, kind: Kind) error{ Closed, ConcurrentRead, ConcurrentWrite, Canceled }!void {
        self.gate.lockUncancelable(self.io);
        defer self.gate.unlock(self.io);
        if (self.state != .open) return error.Closed;
        if (self.canceled.load(.acquire)) return error.Canceled;
        switch (kind) {
            .read => {
                if (self.read_active.load(.acquire)) return error.ConcurrentRead;
                self.read_active.store(true, .release);
            },
            .write => {
                if (self.write_active.load(.acquire)) return error.ConcurrentWrite;
                self.write_active.store(true, .release);
            },
        }
        self.active_operations += 1;
    }

    fn endOperation(self: *Socket, kind: Kind) void {
        self.gate.lockUncancelable(self.io);
        switch (kind) {
            .read => self.read_active.store(false, .release),
            .write => self.write_active.store(false, .release),
        }
        self.active_operations -= 1;
        self.changed.broadcast(self.io);
        self.gate.unlock(self.io);
    }

    fn beginControl(self: *Socket) bool {
        self.gate.lockUncancelable(self.io);
        defer self.gate.unlock(self.io);
        if (self.state == .closed) return false;
        self.active_controls += 1;
        return true;
    }

    fn endControl(self: *Socket) void {
        self.gate.lockUncancelable(self.io);
        self.active_controls -= 1;
        self.changed.broadcast(self.io);
        self.gate.unlock(self.io);
    }

    fn isClosing(self: *Socket) bool {
        self.gate.lockUncancelable(self.io);
        defer self.gate.unlock(self.io);
        return self.state != .open;
    }

    fn normalizeReadError(
        self: *Socket,
        err: ReadError,
    ) ReadError {
        if (self.canceled.load(.acquire)) return error.Canceled;
        if (self.isClosing()) return error.Closed;
        if (self.timed_out.load(.acquire)) return error.Timeout;
        return err;
    }

    fn normalizeWriteError(
        self: *Socket,
        err: WriteError,
    ) WriteError {
        if (self.canceled.load(.acquire)) return error.Canceled;
        if (self.isClosing()) return error.Closed;
        if (self.timed_out.load(.acquire)) return error.Timeout;
        return err;
    }
};

/// Resolve relative timeouts once, before I/O submission. This preserves an
/// absolute deadline through backend dispatch and avoids scheduling work after
/// the deadline has already expired (including on backends without timed I/O).
fn prepareTimeout(io: std.Io, configured: std.Io.Timeout) std.Io.Timeout.Error!std.Io.Timeout {
    const timeout = configured.toDeadline(io);
    switch (timeout) {
        .none => {},
        .deadline => |deadline| {
            if (std.Io.Clock.Timestamp.compare(deadline, .lte, std.Io.Clock.Timestamp.now(io, deadline.clock)))
                return error.Timeout;
        },
        .duration => unreachable,
    }
    return timeout;
}

fn timeoutImmediately() std.Io.Timeout {
    return .{ .duration = .{ .raw = .{ .nanoseconds = 0 }, .clock = .awake } };
}

fn makePair(io: std.Io) ![2]std.Io.net.Stream {
    var address: std.Io.net.IpAddress = .{ .ip4 = .loopback(0) };
    var listener = try address.listen(io, .{ .reuse_address = true });
    defer listener.deinit(io);
    const client_address: std.Io.net.IpAddress = .{ .ip4 = .loopback(listener.socket.address.getPort()) };
    const client = try client_address.connect(io, .{ .mode = .stream });
    const accepted = try listener.accept(io);
    return .{ accepted, client };
}

test "socket wrapper performs local pair I/O and owns close" {
    const io = std.testing.io;
    const pair = try makePair(io);
    var peer = pair[1];
    defer peer.close(io);

    var socket = Socket.init(io, pair[0], .{});
    defer socket.close();

    try std.testing.expectEqual(Socket.State.open, socket.stateOf());
    var peer_buffer: [16]u8 = undefined;
    var peer_writer = peer.writer(io, &peer_buffer);
    try peer_writer.interface.writeAll("ok");
    try peer_writer.interface.flush();

    var buffer: [2]u8 = undefined;
    var data: [1][]u8 = .{buffer[0..]};
    try std.testing.expectEqual(@as(usize, 2), try socket.read(&data));
    try std.testing.expectEqualStrings("ok", &buffer);

    socket.close();
    try std.testing.expectEqual(Socket.State.closed, socket.stateOf());
}

test "socket wrapper applies an immediate read deadline" {
    const io = std.testing.io;
    var pair = try makePair(io);
    defer pair[1].close(io);

    var socket = Socket.init(io, pair[0], .{ .read_timeout = timeoutImmediately() });
    defer socket.close();
    var buffer: [1]u8 = undefined;
    var data: [1][]u8 = .{buffer[0..]};
    try std.testing.expectError(error.Timeout, socket.read(&data));
}

test "socket wrapper rejects expired absolute read and write deadlines" {
    const io = std.testing.io;
    var pair = try makePair(io);
    defer pair[1].close(io);
    const deadline: std.Io.Timeout = .{ .deadline = std.Io.Clock.Timestamp.now(io, .awake) };
    var socket = Socket.init(io, pair[0], .{ .read_timeout = deadline, .write_timeout = deadline });
    defer socket.close();
    var buffer: [1]u8 = undefined;
    var data: [1][]u8 = .{buffer[0..]};
    try std.testing.expectError(error.Timeout, socket.read(&data));
    try std.testing.expectError(error.Timeout, socket.writeBytes("x"));
    try std.testing.expect(!socket.isReadActive());
}

test "socket cancellation interrupts a blocked local read" {
    const io = std.testing.io;
    var pair = try makePair(io);
    defer pair[1].close(io);

    var socket = Socket.init(io, pair[0], .{});
    defer socket.close();

    const ReadResult = struct { value: ?Socket.ReadError = null };
    var result: ReadResult = .{};
    const Worker = struct {
        fn run(s: *Socket, out: *ReadResult) void {
            var buffer: [1]u8 = undefined;
            var data: [1][]u8 = .{buffer[0..]};
            _ = s.read(&data) catch |err| {
                out.value = err;
                return;
            };
        }
    };
    var thread = try std.Thread.spawn(.{}, Worker.run, .{ &socket, &result });
    while (!socket.isReadActive()) std.Thread.yield() catch {};
    socket.cancel();
    thread.join();
    try std.testing.expectEqual(error.Canceled, result.value.?);
    try std.testing.expect(socket.isCanceled());
}

test "socket wrapper rejects a second concurrent read" {
    const io = std.testing.io;
    var pair = try makePair(io);
    defer pair[1].close(io);

    var socket = Socket.init(io, pair[0], .{});
    defer socket.close();
    const Worker = struct {
        fn run(s: *Socket) void {
            var buffer: [1]u8 = undefined;
            var data: [1][]u8 = .{buffer[0..]};
            _ = s.read(&data) catch {};
        }
    };
    var thread = try std.Thread.spawn(.{}, Worker.run, .{&socket});
    while (!socket.isReadActive()) std.Thread.yield() catch {};
    var buffer: [1]u8 = undefined;
    var data: [1][]u8 = .{buffer[0..]};
    try std.testing.expectError(error.ConcurrentRead, socket.read(&data));
    socket.cancel();
    thread.join();
}

test "finite socket deadline allows live data and expires a silent peer" {
    const io = std.testing.io;
    const pair = try makePair(io);
    defer pair[1].close(io);
    var socket = Socket.init(io, pair[0], .{
        .read_timeout = .{ .duration = .{ .clock = .awake, .raw = .fromMilliseconds(300) } },
        .write_timeout = .{ .duration = .{ .clock = .awake, .raw = .fromMilliseconds(1000) } },
    });
    defer socket.close();
    try std.testing.expectEqual(@as(usize, 2), try socket.writeBytes("ok"));
    var peer_buffer: [8]u8 = undefined;
    var reader = pair[1].reader(io, &peer_buffer);
    try std.testing.expectEqualStrings("ok", try reader.interface.take(2));
    var writer = pair[1].writer(io, &peer_buffer);
    try writer.interface.writeAll("r");
    try writer.interface.flush();
    var buffer: [1]u8 = undefined;
    var data: [1][]u8 = .{&buffer};
    try std.testing.expectEqual(@as(usize, 1), try socket.read(&data));
    try std.testing.expectEqualStrings("r", &buffer);
    try std.testing.expectError(error.Timeout, socket.read(&data));
    try std.testing.expectError(error.Timeout, socket.writeBytes("not after timeout"));
}

test "a timed out read retires the stream on every backend" {
    const io = std.testing.io;
    const pair = try makePair(io);
    defer pair[1].close(io);
    var socket = Socket.init(io, pair[0], .{
        .read_timeout = .{ .duration = .{ .clock = .awake, .raw = .fromMilliseconds(50) } },
    });
    defer socket.close();
    var buffer: [1]u8 = undefined;
    var data: [1][]u8 = .{&buffer};
    try std.testing.expectError(error.Timeout, socket.read(&data));
    try std.testing.expectError(error.Timeout, socket.writeBytes("closed after deadline"));
}

test "a write to a peer that never reads expires" {
    const io = std.testing.io;
    const pair = try makePair(io);
    defer pair[1].close(io);
    var socket = Socket.init(io, pair[0], .{
        .write_timeout = .{ .duration = .{ .clock = .awake, .raw = .fromMilliseconds(100) } },
    });
    defer socket.close();
    const chunk: [64 * 1024]u8 = @splat('x');
    // Kernel buffers accept a bounded amount before the write has to wait.
    for (0..4096) |_| {
        _ = socket.writeBytes(&chunk) catch |err| {
            try std.testing.expectEqual(error.Timeout, err);
            return;
        };
    }
    return error.WriteNeverExpired;
}

test "one large write to a peer that never reads expires" {
    const io = std.testing.io;
    const pair = try makePair(io);
    defer pair[1].close(io);
    var socket = Socket.init(io, pair[0], .{
        .write_timeout = .{ .duration = .{ .clock = .awake, .raw = .fromMilliseconds(200) } },
    });
    defer socket.close();
    // A response body arrives as one buffer far larger than the kernel's.
    // Windows takes a whole buffer at once, so it is the next one that waits.
    const body = try std.testing.allocator.alloc(u8, 8 * 1024 * 1024);
    defer std.testing.allocator.free(body);
    @memset(body, 'x');
    for (0..32) |_| {
        var sent: usize = 0;
        while (sent < body.len) {
            sent += socket.writeBytes(body[sent..]) catch |err| {
                try std.testing.expectEqual(error.Timeout, err);
                return;
            };
        }
    }
    return error.WriteNeverExpired;
}

const BlockedRead = struct {
    socket: *Socket,
    failure: ?Socket.ReadError = null,
    done: std.Io.Event = .unset,

    fn run(self: *BlockedRead) void {
        var buffer: [1]u8 = undefined;
        var data: [1][]u8 = .{&buffer};
        _ = self.socket.read(&data) catch |err| {
            self.failure = err;
        };
        self.done.set(self.socket.io);
    }
};

test "cancel wakes a read that is already pending" {
    const io = std.testing.io;
    const pair = try makePair(io);
    defer pair[1].close(io);
    var socket = Socket.init(io, pair[0], .{});
    defer socket.close();
    var blocked: BlockedRead = .{ .socket = &socket };
    const thread = try std.Thread.spawn(.{}, BlockedRead.run, .{&blocked});
    defer thread.join();
    // Give the receive time to reach the kernel, not only the wrapper.
    try std.Io.sleep(io, .fromMilliseconds(100), .awake);
    socket.cancel();
    try blocked.done.waitTimeout(io, .{ .duration = .{ .clock = .awake, .raw = .fromMilliseconds(2000) } });
    try std.testing.expectEqual(error.Canceled, blocked.failure.?);
}

test "close wakes a read that is already pending" {
    const io = std.testing.io;
    const pair = try makePair(io);
    defer pair[1].close(io);
    var socket = Socket.init(io, pair[0], .{});
    var blocked: BlockedRead = .{ .socket = &socket };
    const thread = try std.Thread.spawn(.{}, BlockedRead.run, .{&blocked});
    defer thread.join();
    try std.Io.sleep(io, .fromMilliseconds(100), .awake);
    socket.close();
    try std.testing.expectEqual(Socket.State.closed, socket.stateOf());
    try blocked.done.waitTimeout(io, .{ .duration = .{ .clock = .awake, .raw = .fromMilliseconds(2000) } });
    try std.testing.expectEqual(error.Closed, blocked.failure.?);
}

test "concurrent close callers join one socket owner" {
    const io = std.testing.io;
    const pair = try makePair(io);
    defer pair[1].close(io);
    var socket = Socket.init(io, pair[0], .{});

    var blocked: BlockedRead = .{ .socket = &socket };
    const reader_thread = try std.Thread.spawn(.{}, BlockedRead.run, .{&blocked});
    defer {
        socket.close();
        reader_thread.join();
    }
    try std.Io.sleep(io, .fromMilliseconds(50), .awake);

    const Closer = struct {
        fn run(value: *Socket) void {
            value.close();
        }
    };
    const first = try std.Thread.spawn(.{}, Closer.run, .{&socket});
    const second = try std.Thread.spawn(.{}, Closer.run, .{&socket});
    first.join();
    second.join();
    try std.testing.expectEqual(Socket.State.closed, socket.stateOf());
    try std.testing.expectEqual(error.Closed, blocked.failure.?);
}

test "cancel wakes a write that is already pending" {
    const io = std.testing.io;
    const pair = try makePair(io);
    defer pair[1].close(io);
    var socket = Socket.init(io, pair[0], .{});

    const BlockedWrite = struct {
        socket: *Socket,
        failure: ?Socket.WriteError = null,
        done: std.Io.Event = .unset,

        fn run(self: *@This()) void {
            const chunk: [64 * 1024]u8 = @splat('w');
            while (true) {
                _ = self.socket.writeBytes(&chunk) catch |err| {
                    self.failure = err;
                    break;
                };
            }
            self.done.set(self.socket.io);
        }
    };
    var blocked: BlockedWrite = .{ .socket = &socket };
    const thread = try std.Thread.spawn(.{}, BlockedWrite.run, .{&blocked});
    defer {
        socket.close();
        thread.join();
    }
    // Bounded by time, not by yields: a loaded machine may start the thread late.
    var started = false;
    for (0..2000) |_| {
        started = socket.isWriteActive();
        if (started) break;
        try std.Io.sleep(io, .fromMilliseconds(1), .awake);
    }
    try std.testing.expect(started);
    // `write_active` means the wrapper owns the operation; give the backend a
    // scheduling turn so cancellation exercises an actually submitted write,
    // rather than racing the transition into the kernel.
    try std.Io.sleep(io, .fromMilliseconds(100), .awake);
    socket.cancel();
    try blocked.done.waitTimeout(io, .{ .duration = .{ .clock = .awake, .raw = .fromMilliseconds(2000) } });
    try std.testing.expectEqual(error.Canceled, blocked.failure.?);
}
