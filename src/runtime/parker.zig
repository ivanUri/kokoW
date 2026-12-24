//! Waits for idle connections to become readable without a thread for each one.
//!
//! One thread watches every parked connection: epoll on Linux, an I/O
//! completion port with zero-byte AFD receives on Windows. A connection that
//! has bytes, or whose peer went away, is handed to `Sink.ready`. One that
//! stays silent past the timeout is handed to `Sink.drop`. Every parked node
//! reaches exactly one of the two callbacks (ADR-0074).
const std = @import("std");
const builtin = @import("builtin");
const linux = std.os.linux;
const windows = std.os.windows;

const is_linux = builtin.os.tag == .linux;
const is_windows = builtin.os.tag == .windows;

/// Other targets keep one connection thread per idle connection.
pub const supported = is_linux or is_windows;

/// Longest sleep between checks for expiry and shutdown.
const tick_ms = 20;
/// Sleep while the sink has no room for a ready connection.
const retry_ms = 1;

/// Embedded in the owner. It must stay at one address from `park` until a sink
/// callback receives it, and may be parked again after that.
pub const Node = struct {
    prev: ?*Node = null,
    next: ?*Node = null,
    handle: std.Io.net.Socket.Handle = undefined,
    until_ns: i96 = 0,
    /// The handle is already known to epoll or the completion port.
    registered: bool = false,
    /// Windows: the pending receive was canceled and its completion is due.
    canceled: bool = false,
    status_block: if (is_windows) windows.IO_STATUS_BLOCK else void = undefined,
};

pub const Sink = struct {
    context: *anyopaque,
    /// Takes a readable connection. `false` means there is no room yet; the
    /// node stays parked and is offered again.
    ready: *const fn (context: *anyopaque, node: *Node) bool,
    /// Takes a connection that must be closed: expired, or the parker stopped.
    drop: *const fn (context: *anyopaque, node: *Node) void,
};

pub const Options = struct {
    /// Most connections parked at once; `park` refuses the next one.
    capacity: usize,
    /// How long a parked connection may stay silent. `null` is unbounded.
    timeout_ms: ?u64,
};

const List = struct {
    first: ?*Node = null,
    last: ?*Node = null,

    fn append(self: *List, node: *Node) void {
        node.next = null;
        node.prev = self.last;
        if (self.last) |last| last.next = node else self.first = node;
        self.last = node;
    }

    fn prepend(self: *List, node: *Node) void {
        node.prev = null;
        node.next = self.first;
        if (self.first) |first| first.prev = node else self.last = node;
        self.first = node;
    }

    fn remove(self: *List, node: *Node) void {
        if (node.prev) |prev| prev.next = node.next else self.first = node.next;
        if (node.next) |next| next.prev = node.prev else self.last = node.prev;
        node.prev = null;
        node.next = null;
    }

    fn popFirst(self: *List) ?*Node {
        const node = self.first orelse return null;
        self.remove(node);
        return node;
    }
};

pub const Parker = struct {
    io: std.Io,
    sink: Sink,
    options: Options,
    backend: Backend,
    mutex: std.Io.Mutex = .init,
    /// Silent connections, oldest first; one timeout makes that expiry order.
    waiting: List = .{},
    /// Readable connections the sink had no room for.
    ready: List = .{},
    count: usize = 0,
    /// Canceled receives whose completion has not arrived (Windows).
    canceling: usize = 0,
    stopping: bool = false,
    thread: ?std.Thread = null,

    pub fn init(io: std.Io, sink: Sink, options: Options) !Parker {
        return .{ .io = io, .sink = sink, .options = options, .backend = try Backend.init() };
    }

    /// The parker must stay at one address from here until `deinit`.
    pub fn start(self: *Parker) !void {
        self.thread = try std.Thread.spawn(.{}, run, .{self});
    }

    /// Closes admission, hands over what is readable, drops the rest and joins.
    /// Idempotent.
    pub fn stop(self: *Parker) void {
        const thread = self.thread orelse return;
        self.mutex.lockUncancelable(self.io);
        self.stopping = true;
        self.mutex.unlock(self.io);
        thread.join();
        self.thread = null;
    }

    pub fn deinit(self: *Parker) void {
        self.stop();
        self.backend.deinit();
        self.* = undefined;
    }

    /// Connections parked or waiting for room in the sink.
    pub fn pending(self: *Parker) usize {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.count;
    }

    /// Returns `false` when the parker is stopping or full, or the handle cannot
    /// be watched; the caller still owns the connection then.
    pub fn park(self: *Parker, node: *Node, handle: std.Io.net.Socket.Handle) bool {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (self.stopping or self.count >= self.options.capacity) return false;
        node.handle = handle;
        node.canceled = false;
        node.until_ns = if (self.options.timeout_ms) |ms|
            self.now() +| @as(i96, ms) * std.time.ns_per_ms
        else
            std.math.maxInt(i96);
        // Armed under the lock, so the event cannot be handled before the node
        // is listed.
        if (!self.backend.arm(node)) return false;
        self.waiting.append(node);
        self.count += 1;
        return true;
    }

    fn now(self: *Parker) i96 {
        return std.Io.Clock.now(.awake, self.io).nanoseconds;
    }

    fn run(self: *Parker) void {
        var nodes: [Backend.batch]*Node = undefined;
        var backlog = false;
        while (true) {
            const fired = self.backend.wait(if (backlog) retry_ms else tick_ms, &nodes);
            var dropped: List = .{};
            self.mutex.lockUncancelable(self.io);
            const stopping = self.stopping;
            for (nodes[0..fired]) |node| {
                if (node.canceled) {
                    self.canceling -= 1;
                    dropped.append(node);
                } else {
                    self.waiting.remove(node);
                    self.ready.append(node);
                }
            }
            const time = self.now();
            while (self.waiting.first) |node| {
                if (!stopping and node.until_ns > time) break;
                self.waiting.remove(node);
                self.count -= 1;
                if (self.backend.disarm(node)) {
                    dropped.append(node);
                } else {
                    // The kernel still owns the status block.
                    node.canceled = true;
                    self.canceling += 1;
                }
            }
            // Offered outside the lock: the sink may park again at once.
            while (self.ready.popFirst()) |node| {
                self.mutex.unlock(self.io);
                const taken = self.sink.ready(self.sink.context, node);
                self.mutex.lockUncancelable(self.io);
                if (taken) {
                    self.count -= 1;
                } else {
                    self.ready.prepend(node);
                    break;
                }
            }
            if (stopping) while (self.ready.popFirst()) |node| {
                self.count -= 1;
                dropped.append(node);
            };
            backlog = self.ready.first != null;
            const done = stopping and self.canceling == 0;
            self.mutex.unlock(self.io);

            while (dropped.popFirst()) |node| self.sink.drop(self.sink.context, node);
            if (done) return;
        }
    }
};

const Backend = if (is_linux) Epoll else if (is_windows) CompletionPort else Unsupported;

const Unsupported = struct {
    const batch = 1;
    fn init() error{Unsupported}!Unsupported {
        return error.Unsupported;
    }
    fn deinit(_: *Unsupported) void {}
    fn arm(_: *Unsupported, _: *Node) bool {
        return false;
    }
    fn disarm(_: *Unsupported, _: *Node) bool {
        return true;
    }
    fn wait(_: *Unsupported, _: u32, _: *[batch]*Node) usize {
        return 0;
    }
};

const Epoll = struct {
    const batch = 128;

    fd: linux.fd_t,

    fn init() error{SystemResources}!Epoll {
        const rc = linux.epoll_create1(linux.EPOLL.CLOEXEC);
        if (linux.errno(rc) != .SUCCESS) return error.SystemResources;
        return .{ .fd = @intCast(rc) };
    }

    fn deinit(self: *Epoll) void {
        _ = linux.close(self.fd);
    }

    fn arm(self: *Epoll, node: *Node) bool {
        var event: linux.epoll_event = .{
            .events = linux.EPOLL.IN | linux.EPOLL.RDHUP | linux.EPOLL.ONESHOT,
            .data = .{ .ptr = @intFromPtr(node) },
        };
        const op: u32 = if (node.registered) linux.EPOLL.CTL_MOD else linux.EPOLL.CTL_ADD;
        if (linux.errno(linux.epoll_ctl(self.fd, op, node.handle, &event)) != .SUCCESS) return false;
        node.registered = true;
        return true;
    }

    /// Removal is immediate, so the node can be released at once.
    fn disarm(self: *Epoll, node: *Node) bool {
        _ = linux.epoll_ctl(self.fd, linux.EPOLL.CTL_DEL, node.handle, null);
        node.registered = false;
        return true;
    }

    fn wait(self: *Epoll, timeout_ms: u32, out: *[batch]*Node) usize {
        var events: [batch]linux.epoll_event = undefined;
        const rc = linux.epoll_wait(self.fd, &events, batch, @intCast(timeout_ms));
        // Only an interrupted wait can fail here; the caller loops.
        if (linux.errno(rc) != .SUCCESS) return 0;
        for (events[0..rc], out[0..rc]) |event, *node| node.* = @ptrFromInt(event.data.ptr);
        return rc;
    }
};

const CompletionPort = struct {
    const batch = 1 + 127;
    const all_access = 0x1F0003;

    const CompletionInformation = extern struct {
        port: windows.HANDLE,
        key: ?*anyopaque,
    };

    extern "ntdll" fn NtCreateIoCompletion(
        handle: *windows.HANDLE,
        access: u32,
        attributes: ?*anyopaque,
        concurrent_threads: u32,
    ) callconv(.winapi) windows.NTSTATUS;

    extern "ntdll" fn NtRemoveIoCompletion(
        handle: windows.HANDLE,
        key: *?*anyopaque,
        context: *?*anyopaque,
        status_block: *windows.IO_STATUS_BLOCK,
        timeout: ?*const windows.LARGE_INTEGER,
    ) callconv(.winapi) windows.NTSTATUS;

    port: windows.HANDLE,

    fn init() error{SystemResources}!CompletionPort {
        var port: windows.HANDLE = undefined;
        if (NtCreateIoCompletion(&port, all_access, null, 1) != .SUCCESS) return error.SystemResources;
        return .{ .port = port };
    }

    fn deinit(self: *CompletionPort) void {
        _ = windows.ntdll.NtClose(self.port);
    }

    /// Issues a receive of zero bytes: it completes when data or a disconnect
    /// arrives and consumes nothing. Other operations on the handle pass no
    /// APC context, so they post nothing to the port.
    fn arm(self: *CompletionPort, node: *Node) bool {
        if (!node.registered) {
            var information: CompletionInformation = .{ .port = self.port, .key = null };
            var status_block: windows.IO_STATUS_BLOCK = undefined;
            if (windows.ntdll.NtSetInformationFile(node.handle, &status_block, &information, @sizeOf(CompletionInformation), .Completion) != .SUCCESS)
                return false;
            node.registered = true;
        }
        var nothing: [1]u8 = undefined;
        const buffers = [_]windows.AFD.WSABUF(.@"var"){.{ .buf = &nothing, .len = 0 }};
        const info: windows.AFD.RECV_INFO = .{
            .BufferArray = &buffers,
            .BufferCount = buffers.len,
            .AfdFlags = .{ .NO_FAST_IO = true, .OVERLAPPED = true },
            .TdiFlags = .{ .NORMAL = true },
        };
        const input = std.mem.asBytes(&info);
        return switch (windows.ntdll.NtDeviceIoControlFile(node.handle, null, null, node, &node.status_block, windows.IOCTL.AFD.RECEIVE, input.ptr, @intCast(input.len), null, 0)) {
            .SUCCESS, .PENDING => true,
            else => false,
        };
    }

    /// Cancellation is asynchronous: the completion still arrives.
    fn disarm(_: *CompletionPort, node: *Node) bool {
        var status_block: windows.IO_STATUS_BLOCK = undefined;
        _ = windows.ntdll.NtCancelIoFileEx(node.handle, &node.status_block, &status_block);
        return false;
    }

    fn wait(self: *CompletionPort, timeout_ms: u32, out: *[batch]*Node) usize {
        var count: usize = 0;
        // Block for the first completion, then drain what is already queued.
        // Negative means relative, in 100 ns units.
        var timeout: windows.LARGE_INTEGER = -@as(windows.LARGE_INTEGER, timeout_ms) * 10_000;
        while (count < batch) : (timeout = 0) {
            var key: ?*anyopaque = null;
            var context: ?*anyopaque = null;
            var status_block: windows.IO_STATUS_BLOCK = undefined;
            if (NtRemoveIoCompletion(self.port, &key, &context, &status_block, &timeout) != .SUCCESS) break;
            out[count] = @ptrCast(@alignCast(context orelse continue));
            count += 1;
        }
        return count;
    }
};

const TestSink = struct {
    io: std.Io,
    ready_count: std.atomic.Value(usize) = .init(0),
    drop_count: std.atomic.Value(usize) = .init(0),
    refuse: std.atomic.Value(usize) = .init(0),

    fn sink(self: *TestSink) Sink {
        return .{ .context = self, .ready = onReady, .drop = onDrop };
    }

    fn onReady(context: *anyopaque, _: *Node) bool {
        const self: *TestSink = @ptrCast(@alignCast(context));
        if (self.refuse.load(.acquire) != 0) {
            _ = self.refuse.fetchSub(1, .acq_rel);
            return false;
        }
        _ = self.ready_count.fetchAdd(1, .acq_rel);
        return true;
    }

    fn onDrop(context: *anyopaque, _: *Node) void {
        const self: *TestSink = @ptrCast(@alignCast(context));
        _ = self.drop_count.fetchAdd(1, .acq_rel);
    }

    fn waitFor(self: *TestSink, counter: *std.atomic.Value(usize), value: usize) !void {
        for (0..400) |_| {
            if (counter.load(.acquire) == value) return;
            try std.Io.sleep(self.io, .fromMilliseconds(5), .awake);
        }
        return error.TestTimedOut;
    }
};

const TestPair = struct {
    server: std.Io.net.Server,
    client: std.Io.net.Stream,
    accepted: std.Io.net.Stream,

    fn init(io: std.Io) !TestPair {
        const address = try std.Io.net.IpAddress.parse("127.0.0.1", 0);
        var server = try address.listen(io, .{});
        errdefer server.deinit(io);
        const client = try server.socket.address.connect(io, .{ .mode = .stream });
        errdefer client.close(io);
        return .{ .server = server, .client = client, .accepted = try server.accept(io) };
    }

    fn send(self: *TestPair, io: std.Io, bytes: []const u8) !void {
        var buffer: [16]u8 = undefined;
        var writer = self.client.writer(io, &buffer);
        try writer.interface.writeAll(bytes);
        try writer.interface.flush();
    }

    fn deinit(self: *TestPair, io: std.Io) void {
        self.client.close(io);
        self.accepted.close(io);
        self.server.deinit(io);
    }
};

test "a parked connection is offered once it has bytes, and can be parked again" {
    if (!supported) return error.SkipZigTest;
    const io = std.testing.io;
    var pair = try TestPair.init(io);
    defer pair.deinit(io);
    var events: TestSink = .{ .io = io };
    var parker = try Parker.init(io, events.sink(), .{ .capacity = 4, .timeout_ms = null });
    defer parker.deinit();
    try parker.start();
    var node: Node = .{};

    try std.testing.expect(parker.park(&node, pair.accepted.socket.handle));
    try std.Io.sleep(io, .fromMilliseconds(60), .awake);
    try std.testing.expectEqual(@as(usize, 0), events.ready_count.load(.acquire));
    events.refuse.store(3, .release);
    try pair.send(io, "a");
    try events.waitFor(&events.ready_count, 1);

    // The byte was not consumed, so parking again reports it at once.
    try std.testing.expect(parker.park(&node, pair.accepted.socket.handle));
    try events.waitFor(&events.ready_count, 2);
    try std.testing.expectEqual(@as(usize, 0), events.drop_count.load(.acquire));
}

test "a silent parked connection is dropped after the timeout" {
    if (!supported) return error.SkipZigTest;
    const io = std.testing.io;
    var pair = try TestPair.init(io);
    defer pair.deinit(io);
    var events: TestSink = .{ .io = io };
    var parker = try Parker.init(io, events.sink(), .{ .capacity = 4, .timeout_ms = 50 });
    defer parker.deinit();
    try parker.start();
    var node: Node = .{};

    try std.testing.expect(parker.park(&node, pair.accepted.socket.handle));
    try events.waitFor(&events.drop_count, 1);
    try std.testing.expectEqual(@as(usize, 0), events.ready_count.load(.acquire));
}

test "capacity is bounded and stop drops what is still silent" {
    if (!supported) return error.SkipZigTest;
    const io = std.testing.io;
    var first = try TestPair.init(io);
    defer first.deinit(io);
    var second = try TestPair.init(io);
    defer second.deinit(io);
    var events: TestSink = .{ .io = io };
    var parker = try Parker.init(io, events.sink(), .{ .capacity = 1, .timeout_ms = null });
    defer parker.deinit();
    try parker.start();
    var a: Node = .{};
    var b: Node = .{};

    try std.testing.expect(parker.park(&a, first.accepted.socket.handle));
    try std.testing.expect(!parker.park(&b, second.accepted.socket.handle));
    parker.stop();
    try std.testing.expectEqual(@as(usize, 1), events.drop_count.load(.acquire));
    try std.testing.expect(!parker.park(&b, second.accepted.socket.handle));
}
