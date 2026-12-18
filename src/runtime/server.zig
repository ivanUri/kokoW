//! HTTP runtime server adapter.
//!
//! This module owns listener/connection lifecycle and protocol adaptation only.
//! Business logic enters through `Dispatcher`; the runtime never imports or
//! owns an application/router. The dispatcher context is borrowed for the
//! server lifetime and its owner must outlive `serve` and all queued tasks.
const std = @import("std");
const http = @import("../http/root.zig");
const core_config = @import("../core/config.zig");
const cancellation = @import("cancellation.zig");
const deadline = @import("deadline.zig");
const transport = @import("transport.zig");
const concurrent = @import("concurrent.zig");
const http1 = @import("../http/http1/root.zig");
const connection = @import("connection.zig");
const health = @import("health.zig");
const observability = @import("../observability/events.zig");

pub const max_headers = 64;
pub const max_response_headers = 32;

pub const DispatchFn = *const fn (
    context: *anyopaque,
    allocator: std.mem.Allocator,
    request: http.Request,
    token: *const cancellation.Token,
    request_deadline: *const deadline.Deadline,
    io: ?std.Io,
) http.Response;

pub const Dispatcher = struct {
    /// Borrowed application context. The caller owns it and controls its
    /// lifetime; the runtime only passes it to `dispatch`.
    context: *anyopaque,
    dispatch: DispatchFn,

    pub fn call(
        self: Dispatcher,
        allocator: std.mem.Allocator,
        request: http.Request,
        token: *const cancellation.Token,
        request_deadline: *const deadline.Deadline,
        io: ?std.Io,
    ) http.Response {
        return self.dispatch(self.context, allocator, request, token, request_deadline, io);
    }
};

/// Coordinates an external shutdown request with the listener owned by
/// `serveWithShutdown`. The controller is application-owned and may be
/// signaled by a platform signal handler or another control thread. Requesting
/// shutdown wakes a blocked accept call; already accepted connections are
/// drained by the worker pool before serve returns.
pub const ShutdownController = struct {
    io: std.Io,
    requested: std.atomic.Value(bool) = .init(false),
    gate: std.Io.Mutex = .init,
    listener: ?*std.Io.net.Server = null,
    listener_closed: bool = false,

    pub fn init(io: std.Io) ShutdownController {
        return .{ .io = io };
    }

    pub fn request(self: *ShutdownController) void {
        self.requested.store(true, .release);
        self.gate.lockUncancelable(self.io);
        if (self.listener) |listener| {
            if (!self.listener_closed) {
                listener.socket.close(self.io);
                self.listener_closed = true;
            }
        }
        self.gate.unlock(self.io);
    }

    pub fn isRequested(self: *const ShutdownController) bool {
        return self.requested.load(.acquire);
    }

    fn attach(self: *ShutdownController, listener: *std.Io.net.Server) void {
        self.gate.lockUncancelable(self.io);
        self.listener = listener;
        const requested = self.requested.load(.acquire);
        if (requested) {
            listener.socket.close(self.io);
            self.listener_closed = true;
        }
        self.gate.unlock(self.io);
    }

    fn detach(self: *ShutdownController, listener: *std.Io.net.Server) bool {
        self.gate.lockUncancelable(self.io);
        const closed = if (self.listener == listener) self.listener_closed else false;
        if (self.listener == listener) {
            self.listener = null;
            self.listener_closed = false;
        }
        self.gate.unlock(self.io);
        return closed;
    }
};

pub const Options = struct {
    max_body_bytes: usize = 1024 * 1024,
    max_headers: usize = max_headers,
    max_response_headers: usize = max_response_headers,
    request_timeout_ms: ?u64 = null,
    write_timeout_ms: ?u64 = null,
    shutdown_timeout_ms: ?u64 = null,
    max_workers: usize = 4,
    queue_capacity: usize = 64,
    keep_alive: bool = true,
    max_requests_per_connection: ?usize = 100,
    max_connections: ?usize = null,
    observability: ?*observability.Hooks = null,
    health: ?*health.State = null,

    pub fn fromConfig(config: core_config.Config) Options {
        return .{
            .max_body_bytes = config.max_body_bytes,
            .max_headers = config.max_headers,
            .max_response_headers = config.max_response_headers,
            .request_timeout_ms = config.read_timeout_ms,
            .write_timeout_ms = config.write_timeout_ms,
            .shutdown_timeout_ms = config.shutdown_timeout_ms,
            .max_connections = config.max_connections,
            .max_workers = config.max_workers,
            .queue_capacity = config.queue_capacity,
        };
    }

    pub fn validate(self: Options) !void {
        if (self.max_body_bytes == 0) return error.InvalidBodyLimit;
        if (self.max_headers == 0 or self.max_headers > max_headers) return error.InvalidHeaderLimit;
        if (self.max_response_headers == 0 or self.max_response_headers > max_response_headers) return error.InvalidResponseHeaderLimit;
        if (self.max_connections) |limit| if (limit == 0) return error.InvalidConnectionLimit;
        if (self.max_workers == 0) return error.InvalidWorkerLimit;
        if (self.queue_capacity == 0) return error.InvalidQueueLimit;
        if (self.max_requests_per_connection) |limit| if (limit == 0) return error.InvalidRequestLimit;
        if (self.shutdown_timeout_ms) |timeout| if (timeout == 0) return error.InvalidShutdownTimeout;
    }
};

fn reservedHeader(name: []const u8) bool {
    for ([_][]const u8{ "content-length", "transfer-encoding", "connection", "content-type", "trailer", "upgrade", "x-request-id" }) |reserved| {
        if (std.ascii.eqlIgnoreCase(name, reserved)) return true;
    }
    return false;
}

fn writeError(req: *std.http.Server.Request, status: http.Status, message: []const u8) !void {
    // Errors are deliberately non-reusable: the request body may be unread,
    // so retaining the connection could reinterpret leftover bytes as a head.
    req.head.expect = null;
    try req.respond(message, .{
        .status = status,
        .version = req.head.version,
        .keep_alive = false,
        .extra_headers = &.{.{ .name = "content-type", .value = "text/plain; charset=utf-8" }},
    });
}

fn writeErrorAndClose(req: *std.http.Server.Request, status: http.Status, message: []const u8, options: Options) !bool {
    try writeError(req, status, message);
    // An invalid head/body may not have a safe normalized path to report.
    // Count the actual wire response without emitting unvalidated metadata.
    if (options.observability) |hooks| {
        if (hooks.metrics) |metrics| metrics.observe(@intCast(@backingInt(status)), 0);
    }
    return false;
}

fn responseValid(response: http.Response, options: Options) bool {
    const code = @backingInt(response.status);
    if (response.headers.len > options.max_response_headers or !http.isHeaderValue(response.content_type) or
        code < 200 or code > 599) return false;
    for (response.headers) |header| {
        if (!http.isToken(header.name) or !http.isHeaderValue(header.value) or reservedHeader(header.name)) return false;
    }
    const no_body = code == 204 or code == 205 or code == 304;
    return response.stream == null or (!no_body and response.body.len == 0);
}

fn writeResponse(req: *std.http.Server.Request, response: http.Response, keep_alive: bool, request_id: []const u8) !void {
    var headers: [max_response_headers + 2]http.Header = undefined;
    const code = @backingInt(response.status);
    headers[0] = .{ .name = "content-type", .value = response.content_type };
    for (response.headers, 0..) |header, i| headers[i + 1] = header;
    const header_count = if (request_id.len == 0) response.headers.len + 1 else blk: {
        headers[response.headers.len + 1] = .{ .name = "x-request-id", .value = request_id };
        break :blk response.headers.len + 2;
    };

    const no_body = code == 204 or code == 205 or code == 304;
    if (response.stream) |stream| {
        var stream_buffer: [4096]u8 = undefined;
        var body = try req.respondStreaming(&stream_buffer, .{
            .respond_options = .{
                .status = response.status,
                .version = req.head.version,
                .keep_alive = keep_alive,
                .extra_headers = headers[0..header_count],
                .transfer_encoding = .chunked,
            },
        });
        stream.write(stream.context, &body.writer) catch return error.StreamFailed;
        return body.end();
    }

    try req.respond(if (no_body) "" else response.body, .{
        .status = response.status,
        .version = req.head.version,
        .keep_alive = keep_alive,
        .extra_headers = headers[0..header_count],
        .transfer_encoding = if (code == 204 or code == 304) .none else null,
    });
}

/// Handles one request using a caller-owned in-memory reader/writer. The
/// adapter does not own either I/O object and never closes them.
pub fn handleOne(
    dispatcher: Dispatcher,
    allocator: std.mem.Allocator,
    input: *std.Io.Reader,
    output: *std.Io.Writer,
    options: Options,
) !void {
    return handleOneWithIo(null, dispatcher, allocator, input, output, options);
}

pub fn handleOneWithIo(
    io: ?std.Io,
    dispatcher: Dispatcher,
    allocator: std.mem.Allocator,
    input: *std.Io.Reader,
    output: *std.Io.Writer,
    options: Options,
) !void {
    try options.validate();
    var http_server = std.http.Server.init(input, output);
    var loop = try http1.RequestLoop.init(1);
    _ = try handleRequest(io, dispatcher, allocator, &http_server, options, true, &loop);
}

/// Serves a bounded request sequence on one already-owned connection. The
/// loop is serial by construction; dispatch/response lifecycle state cannot
/// overlap on a single HTTP/1 connection.
pub fn handleConnectionWithIo(
    io: ?std.Io,
    dispatcher: Dispatcher,
    allocator: std.mem.Allocator,
    input: *std.Io.Reader,
    output: *std.Io.Writer,
    options: Options,
) !void {
    try options.validate();
    var http_server = std.http.Server.init(input, output);
    var loop = try http1.RequestLoop.init(options.max_requests_per_connection);
    while (true) {
        const force_close = options.max_requests_per_connection != null and
            loop.served + 1 >= options.max_requests_per_connection.?;
        const keep_alive = try handleRequest(io, dispatcher, allocator, &http_server, options, force_close, &loop);
        if (!keep_alive) break;
    }
}

fn handleRequest(
    io: ?std.Io,
    dispatcher: Dispatcher,
    allocator: std.mem.Allocator,
    http_server: *std.http.Server,
    options: Options,
    force_close: bool,
    loop: *http1.RequestLoop,
) !bool {
    var scope = transport.RequestScope.init(allocator, io, options.request_timeout_ms, options.write_timeout_ms);
    defer scope.close();
    try scope.begin();
    var req = try http_server.receiveHead();
    try loop.accept();

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    if (req.head.method == .CONNECT or req.head.method == .TRACE)
        return writeErrorAndClose(&req, .not_implemented, "Unsupported method", options);
    const declared = req.head.content_length orelse 0;
    if (declared > options.max_body_bytes) return writeErrorAndClose(&req, .payload_too_large, "Request body too large", options);
    if (req.head.transfer_encoding != .none and req.head.transfer_encoding != .chunked) {
        if (req.head.content_length != null) return writeErrorAndClose(&req, .bad_request, "Ambiguous framing", options);
        return writeErrorAndClose(&req, .not_implemented, "Transfer encoding unsupported", options);
    }
    if (req.head.transfer_encoding == .chunked and req.head.content_length != null)
        return writeErrorAndClose(&req, .bad_request, "Ambiguous framing", options);
    if (req.head.transfer_compression != .identity) return writeErrorAndClose(&req, .unsupported_media_type, "Content encoding unsupported", options);
    if (req.head.expect) |expect| {
        if ((declared == 0 and req.head.transfer_encoding == .none) or !std.ascii.eqlIgnoreCase(expect, "100-continue"))
            return writeErrorAndClose(&req, .expectation_failed, "Unsupported expectation", options);
        req.head.expect = "100-continue";
    }
    if (declared > 0 and !req.head.method.requestHasBody())
        return writeErrorAndClose(&req, .bad_request, "Body unsupported for method", options);

    // The head is backed by std.http's transport buffer. Copy target and
    // headers into the request arena before reading a body, because body reads
    // may invalidate that buffer. The arena is owned by this request only.
    const target = try a.dupe(u8, req.head.target);
    var headers: std.ArrayList(http.Header) = .empty;
    var host_count: usize = 0;
    var cursor = req.iterateHeaders();
    while (cursor.next()) |header| {
        if (headers.items.len == options.max_headers) return writeErrorAndClose(&req, .request_header_fields_too_large, "Too many headers", options);
        if (!http.isToken(header.name) or !http.isHeaderValue(header.value))
            return writeErrorAndClose(&req, .bad_request, "Invalid header", options);
        if (std.ascii.eqlIgnoreCase(header.name, "host")) {
            host_count += 1;
            if (host_count > 1 or header.value.len == 0) return writeErrorAndClose(&req, .bad_request, "Invalid host", options);
        }
        if (std.ascii.eqlIgnoreCase(header.name, "upgrade")) return writeErrorAndClose(&req, .not_implemented, "Upgrade unsupported", options);
        try headers.append(a, .{ .name = try a.dupe(u8, header.name), .value = try a.dupe(u8, header.value) });
    }
    if (req.head.version == .@"HTTP/1.1" and host_count != 1)
        return writeErrorAndClose(&req, .bad_request, "Host required", options);

    var request = http.Request.init(req.head.method, target, headers.items, "") catch
        return writeErrorAndClose(&req, .bad_request, "Invalid request target", options);
    var request_id_buffer: [32]u8 = undefined;
    const request_id = if (options.observability) |hooks| hooks.nextRequestId(&request_id_buffer) else "";
    request.request_id = request_id;
    if (observability.parseTraceParent(request.header("traceparent") orelse "")) |trace| {
        request.trace_id = trace.trace_id;
        request.span_id = trace.span_id;
    }
    if (declared > 0) {
        const body = try a.alloc(u8, @intCast(declared));
        var buffer: [4096]u8 = undefined;
        const reader = try req.readerExpectContinue(&buffer);
        reader.readSliceAll(body) catch return writeErrorAndClose(&req, .bad_request, "Incomplete request body", options);
        request.body = body;
    } else if (req.head.transfer_encoding == .chunked) {
        const body = try a.alloc(u8, options.max_body_bytes + 1);
        var buffer: [4096]u8 = undefined;
        const reader = try req.readerExpectContinue(&buffer);
        var total: usize = 0;
        while (total < body.len) {
            const n = reader.readSliceShort(body[total..]) catch return writeErrorAndClose(&req, .bad_request, "Incomplete request body", options);
            total += n;
            if (n == 0) break;
        }
        if (total > options.max_body_bytes) return writeErrorAndClose(&req, .payload_too_large, "Request body too large", options);
        request.body = body[0..total];
    }

    try scope.dispatch();
    const candidate = dispatcher.call(a, request, &scope.cancellation, &scope.deadline, io);
    const rejected = !responseValid(candidate, options);
    const response = if (rejected) http.Response.text("Internal server error").withStatus(.internal_server_error) else candidate;
    try scope.write();
    const response_plan = try loop.planResponse(.{
        .version = if (req.head.version == .@"HTTP/1.1") .http_1_1 else .http_1_0,
        .connection_close = !req.head.keep_alive,
        .connection_keep_alive = req.head.keep_alive,
    }, .{
        .status = @backingInt(response.status),
        .body_length = if (response.stream == null) response.body.len else null,
        .streaming = response.stream != null,
        .force_close = force_close or rejected or !options.keep_alive,
    });
    try writeResponse(&req, response, response_plan.keep_alive, request_id);
    try loop.finish(response_plan);
    if (options.observability) |hooks| {
        const duration_ns: u64 = if (io) |actual_io| if (scope.started) |started| blk: {
            const elapsed = started.durationTo(std.Io.Clock.Timestamp.now(actual_io, .awake)).raw.nanoseconds;
            break :blk if (elapsed > 0) @intCast(elapsed) else 0;
        } else 0 else 0;
        hooks.record(.{
            .request_id = request_id,
            .method = @tagName(request.method),
            .path = request.path,
            .trace_id = request.trace_id,
            .span_id = request.span_id,
            .status = @intCast(@backingInt(response.status)),
            .duration_ns = duration_ns,
        });
    }
    return response_plan.keep_alive;
}

const ConnectionTask = struct {
    io: std.Io,
    allocator: std.mem.Allocator,
    stream: std.Io.net.Stream,
    dispatcher: Dispatcher,
    options: Options,
};

fn runConnection(raw: *anyopaque) void {
    const task: *ConnectionTask = @ptrCast(@alignCast(raw));
    if (task.options.observability) |hooks| {
        if (hooks.metrics) |metrics| metrics.recordConnectionStarted();
    }
    defer {
        if (task.options.observability) |hooks| {
            if (hooks.metrics) |metrics| metrics.recordConnectionFinished();
        }
    }
    var owned = connection.Connection.init(task.io, task.stream, .{
        .read_timeout = connection.timeoutFromMilliseconds(task.options.request_timeout_ms),
        .write_timeout = connection.timeoutFromMilliseconds(task.options.write_timeout_ms),
    });
    defer owned.close();

    var reader = owned.reader();
    var writer = owned.writer();
    handleConnectionWithIo(task.io, task.dispatcher, task.allocator, &reader.interface, &writer.interface, task.options) catch |err| {
        if (err == error.Timeout) {
            if (task.options.observability) |hooks| {
                if (hooks.metrics) |metrics| metrics.recordTimeout();
            }
        }
        if (reader.last_error) |read_err| {
            std.log.debug("HTTP connection ended: {s} (socket read: {s})", .{ @errorName(err), @errorName(read_err) });
        } else if (writer.last_error) |write_err| {
            std.log.debug("HTTP connection ended: {s} (socket write: {s})", .{ @errorName(err), @errorName(write_err) });
        } else {
            std.log.debug("HTTP connection ended: {s}", .{@errorName(err)});
        }
    };
}

fn destroyConnection(raw: *anyopaque) void {
    const task: *ConnectionTask = @ptrCast(@alignCast(raw));
    task.allocator.destroy(task);
}

/// Accepts streams and transfers each accepted stream to the bounded worker
/// pool. The runtime owns each accepted stream exactly once: either the task
/// owns it after submission, or this function closes it on rejection.
pub fn serve(
    io: std.Io,
    allocator: std.mem.Allocator,
    address: std.Io.net.IpAddress,
    dispatcher: Dispatcher,
    options: Options,
) !void {
    return serveWithShutdown(io, allocator, address, dispatcher, options, null);
}

/// Serves until the connection limit is reached or `shutdown.request()` is
/// called. Shutdown stops the listener, rejects new accepts, drains accepted
/// tasks and joins workers before returning. The configured shutdown timeout is
/// reserved for the future hard-cancel policy; active tasks are never
/// forcefully interrupted by this API.
pub fn serveWithShutdown(
    io: std.Io,
    allocator: std.mem.Allocator,
    address: std.Io.net.IpAddress,
    dispatcher: Dispatcher,
    options: Options,
    shutdown: ?*ShutdownController,
) !void {
    try options.validate();
    if (options.health) |state| state.markStarting();
    var listener = address.listen(io, .{ .reuse_address = true }) catch |err| {
        if (options.health) |state| state.markFailed();
        return err;
    };
    defer {
        const listener_closed = if (shutdown) |controller| controller.detach(&listener) else false;
        if (!listener_closed) listener.deinit(io);
        if (options.health) |state| state.markStopped();
    }
    if (shutdown) |controller| controller.attach(&listener);

    var pool = try concurrent.Pool.init(io, allocator, .{
        .worker_count = options.max_workers,
        .queue_capacity = options.queue_capacity,
    });
    defer pool.deinit();
    try pool.start();
    if (options.health) |state| state.markReady();
    defer {
        if (options.health) |state| state.markDraining();
        pool.shutdown(.drain);
        pool.join() catch {};
    }

    var accepted: usize = 0;
    while (!((shutdown != null and shutdown.?.isRequested()) or
        (options.max_connections != null and accepted >= options.max_connections.?)))
    {
        const stream = listener.accept(io) catch |err| {
            if (shutdown != null and shutdown.?.isRequested()) return;
            return err;
        };
        if (shutdown != null and shutdown.?.isRequested()) {
            stream.close(io);
            break;
        }
        accepted += 1;
        if (options.observability) |hooks| {
            if (hooks.metrics) |metrics| metrics.recordAcceptedConnection();
        }
        const task = allocator.create(ConnectionTask) catch {
            stream.close(io);
            continue;
        };
        task.* = .{ .io = io, .allocator = allocator, .stream = stream, .dispatcher = dispatcher, .options = options };
        pool.trySubmit(.{
            .context = @ptrCast(task),
            .run = runConnection,
            .destroy = destroyConnection,
        }) catch {
            if (options.observability) |hooks| {
                if (hooks.metrics) |metrics| {
                    metrics.recordQueueRejection();
                    metrics.setQueuedTasks(pool.stats().queued);
                }
            }
            stream.close(io);
            allocator.destroy(task);
        };
        if (options.observability) |hooks| {
            if (hooks.metrics) |metrics| metrics.setQueuedTasks(pool.stats().queued);
        }
    }
}

fn testDispatch(
    _: *anyopaque,
    _: std.mem.Allocator,
    _: http.Request,
    _: *const cancellation.Token,
    _: *const deadline.Deadline,
    _: ?std.Io,
) http.Response {
    return http.Response.text("ok");
}

test "runtime server validates options and dispatches through an interface" {
    var context: u8 = 0;
    const dispatcher: Dispatcher = .{ .context = @ptrCast(&context), .dispatch = testDispatch };
    var reader = std.Io.Reader.fixed("GET / HTTP/1.1\r\nHost: localhost\r\n\r\n");
    var output = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer output.deinit();
    try handleOne(dispatcher, std.testing.allocator, &reader, &output.writer, .{});
    try std.testing.expect(std.mem.find(u8, output.written(), "200 OK") != null);
    try std.testing.expectError(error.InvalidWorkerLimit, (Options{ .max_workers = 0 }).validate());
}

test "shutdown controller is sticky before a listener is attached" {
    var controller = ShutdownController.init(std.testing.io);
    try std.testing.expect(!controller.isRequested());
    controller.request();
    try std.testing.expect(controller.isRequested());
}

const ShutdownServeTest = struct {
    io: std.Io,
    allocator: std.mem.Allocator,
    controller: *ShutdownController,
    health: *health.State,
    done: std.Io.Event = .unset,
    result: ?anyerror = null,
};

fn runShutdownServeTest(context: *ShutdownServeTest) void {
    const address = std.Io.net.IpAddress{ .ip4 = .loopback(0) };
    serveWithShutdown(
        context.io,
        context.allocator,
        address,
        .{ .context = undefined, .dispatch = testDispatch },
        .{ .max_workers = 1, .queue_capacity = 1, .health = context.health },
        context.controller,
    ) catch |err| {
        context.result = err;
        context.done.set(context.io);
        return;
    };
    context.result = null;
    context.done.set(context.io);
}

test "shutdown controller wakes accept and drains the pool" {
    var controller = ShutdownController.init(std.testing.io);
    var health_state = health.State{};
    var state = ShutdownServeTest{
        .io = std.testing.io,
        .allocator = std.testing.allocator,
        .controller = &controller,
        .health = &health_state,
    };
    const thread = try std.Thread.spawn(.{}, runShutdownServeTest, .{&state});
    controller.request();
    state.done.waitUncancelable(std.testing.io);
    thread.join();
    try std.testing.expect(state.result == null);
    try std.testing.expectEqual(health.Status.stopped, health_state.snapshot().status);
}
