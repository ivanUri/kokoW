//! HTTP runtime server adapter.
//!
//! This module owns listener/connection lifecycle and protocol adaptation only.
//! Business logic enters through `Dispatcher`; the runtime never imports or
//! owns an application/router. The dispatcher context is borrowed for the
//! server lifetime and its owner must outlive `serve` and all queued tasks.
const std = @import("std");
const builtin = @import("builtin");
const http = @import("../http/root.zig");
const core_config = @import("../core/config.zig");
const cancellation = @import("cancellation.zig");
const deadline = @import("deadline.zig");
const transport = @import("transport.zig");
const concurrent = @import("concurrent.zig");
const http1 = @import("../http/http1/root.zig");
const request_body = @import("../http/http1/body.zig");
const connection = @import("connection.zig");
const listening = @import("listener.zig");
const health = @import("health.zig");
const parker = @import("parker.zig");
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
/// signaled by a normal control thread (never an async signal handler). Requesting
/// shutdown wakes a blocked accept call; already accepted connections are
/// drained by the worker pool before serve returns.
pub const ShutdownController = struct {
    io: std.Io,
    requested: std.atomic.Value(bool) = .init(false),
    gate: std.Io.Mutex = .init,
    listener: ?*std.Io.net.Server = null,
    listener_closed: bool = false,
    listener_interrupted: bool = false,

    pub fn init(io: std.Io) ShutdownController {
        return .{ .io = io };
    }

    pub fn request(self: *ShutdownController) void {
        self.requested.store(true, .release);
        self.gate.lockUncancelable(self.io);
        if (self.listener) |listener| {
            self.interrupt(listener);
        }
        self.gate.unlock(self.io);
    }

    pub fn isRequested(self: *const ShutdownController) bool {
        return self.requested.load(.acquire);
    }

    /// Snapshot the currently bound address (including a kernel-assigned port).
    pub fn boundAddress(self: *ShutdownController) ?std.Io.net.IpAddress {
        self.gate.lockUncancelable(self.io);
        defer self.gate.unlock(self.io);
        if (self.isRequested()) return null;
        return if (self.listener) |listener| listener.socket.address else null;
    }

    fn attach(self: *ShutdownController, listener: *std.Io.net.Server) void {
        self.gate.lockUncancelable(self.io);
        self.listener = listener;
        self.gate.unlock(self.io);
    }

    fn interrupt(self: *ShutdownController, listener: *std.Io.net.Server) void {
        if (self.listener_interrupted) return;
        // Only Linux wakes a blocked accept when a listening socket is shut
        // down, and closing it under accept is unsafe.
        if (builtin.os.tag != .linux) {
            // Zig 0.17.1 cannot shut down a listening AFD socket. Closing it
            // concurrently can panic in accept. Wake accept with a local peer
            // instead; the owner drops it before dispatch and closes the listener.
            const endpoint = wakeEndpoint(listener.socket.address);
            const peer = endpoint.connect(self.io, .{ .mode = .stream }) catch |err| {
                std.log.warn("could not wake the listener: {s}", .{@errorName(err)});
                return;
            };
            peer.close(self.io);
            self.listener_interrupted = true;
            return;
        }
        self.listener_interrupted = true;
        // Linux shutdown wakes accept without prematurely releasing the FD.
        const stream = std.Io.net.Stream{ .socket = listener.socket };
        stream.shutdown(self.io, .both) catch {
            listener.socket.close(self.io);
            self.listener_closed = true;
        };
    }

    fn wakeEndpoint(address: std.Io.net.IpAddress) std.Io.net.IpAddress {
        return switch (address) {
            .ip4 => |ip| if (std.mem.allEqual(u8, &ip.bytes, 0)) .{ .ip4 = .loopback(ip.port) } else address,
            .ip6 => |ip| if (std.mem.allEqual(u8, &ip.bytes, 0)) .{ .ip6 = .loopback(ip.port) } else address,
        };
    }

    fn detach(self: *ShutdownController, listener: *std.Io.net.Server) bool {
        self.gate.lockUncancelable(self.io);
        const closed = if (self.listener == listener) self.listener_closed else false;
        if (self.listener == listener) {
            self.listener = null;
            self.listener_closed = false;
            self.listener_interrupted = false;
        }
        self.gate.unlock(self.io);
        return closed;
    }
};

pub const Options = struct {
    max_body_bytes: usize = 1024 * 1024,
    max_headers: usize = max_headers,
    max_response_headers: usize = max_response_headers,
    /// Absolute budget for receiving one request (head and body), counted
    /// from when a worker starts waiting for it. `null` removes the bound.
    request_timeout_ms: ?u64 = core_config.default_io_timeout_ms,
    write_timeout_ms: ?u64 = core_config.default_io_timeout_ms,
    shutdown_timeout_ms: ?u64 = core_config.default_io_timeout_ms,
    /// Handlers running at the same time.
    max_workers: usize = core_config.default_max_workers,
    /// Connections served at the same time, each on its own thread while it
    /// reads and writes. Never fewer than `max_workers` are started.
    connection_threads: usize = core_config.default_connection_threads,
    queue_capacity: usize = 64,
    /// Connections that may wait for a request without holding a connection
    /// thread (ADR-0074). Beyond it, and on targets without readiness support,
    /// a waiting connection holds a thread. `0` turns parking off.
    max_idle_connections: usize = 4096,
    keep_alive: bool = true,
    max_requests_per_connection: ?usize = 100,
    max_connections: ?usize = null,
    observability: ?*observability.Hooks = null,
    health: ?*health.State = null,
    /// Ports tried in turn, starting at the requested one, while a port is in
    /// use or refused. `1` fails on the first (ADR-0076).
    port_attempts: u16 = 1,
    /// Called once with the bound address, before the first connection is
    /// accepted.
    on_listening: ?*const fn (std.Io.net.IpAddress) void = null,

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
            .connection_threads = config.connection_threads,
            .queue_capacity = config.queue_capacity,
        };
    }

    pub fn validate(self: Options) !void {
        // Chunked request admission uses one sentinel byte to detect an
        // oversized body; reject the only value for which max + 1 overflows.
        if (self.max_body_bytes == 0 or self.max_body_bytes == std.math.maxInt(usize)) return error.InvalidBodyLimit;
        if (self.max_headers == 0 or self.max_headers > max_headers) return error.InvalidHeaderLimit;
        if (self.max_response_headers == 0 or self.max_response_headers > max_response_headers) return error.InvalidResponseHeaderLimit;
        if (self.max_connections) |limit| if (limit == 0) return error.InvalidConnectionLimit;
        if (self.max_workers == 0) return error.InvalidWorkerLimit;
        if (self.connection_threads == 0) return error.InvalidConnectionThreadLimit;
        if (self.queue_capacity == 0) return error.InvalidQueueLimit;
        if (self.port_attempts == 0) return error.InvalidPortAttempts;
        if (self.max_requests_per_connection) |limit| if (limit == 0) return error.InvalidRequestLimit;
        const max_ms = std.math.maxInt(u64) / std.time.ns_per_ms;
        if (self.request_timeout_ms) |timeout| if (timeout == 0 or timeout > max_ms) return error.InvalidReadTimeout;
        if (self.write_timeout_ms) |timeout| if (timeout == 0 or timeout > max_ms) return error.InvalidWriteTimeout;
        if (self.shutdown_timeout_ms) |timeout| if (timeout == 0 or timeout > max_ms) return error.InvalidShutdownTimeout;
    }
};

fn reservedHeader(name: []const u8) bool {
    for ([_][]const u8{ "content-length", "transfer-encoding", "connection", "content-type", "trailer", "upgrade", "sec-websocket-accept", "sec-websocket-protocol", "sec-websocket-extensions", "x-request-id" }) |reserved| {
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
        code > 599 or (code < 200 and code != 101)) return false;
    if (response.websocket_upgrade != null) {
        if (code != 101 or response.body.len != 0 or response.stream != null or response.file_body != null) return false;
    } else if (code == 101) return false;
    for (response.headers) |header| {
        if (!http.isToken(header.name) or !http.isHeaderValue(header.value) or reservedHeader(header.name)) return false;
    }
    const no_body = code == 204 or code == 205 or code == 304;
    if (response.file_body) |file| {
        if (no_body or response.body.len != 0 or response.stream != null or response.websocket_upgrade != null) return false;
        _ = std.math.add(u64, file.offset, file.length) catch return false;
    }
    return response.stream == null or (!no_body and response.body.len == 0);
}

fn writeResponse(req: *std.http.Server.Request, response: http.Response, keep_alive: bool, request_id: []const u8) !void {
    var headers: [max_response_headers + 2]http.Header = undefined;
    const code = @backingInt(response.status);
    headers[0] = .{ .name = "content-type", .value = response.content_type };
    for (response.headers, 0..) |header, i| headers[i + 1] = header;
    // Serialization owns the response's resources on every outcome.
    defer {
        var owned_response = response;
        owned_response.deinit();
    }
    const header_count = if (request_id.len == 0) response.headers.len + 1 else blk: {
        headers[response.headers.len + 1] = .{ .name = "x-request-id", .value = request_id };
        break :blk response.headers.len + 2;
    };

    const no_body = code == 204 or code == 205 or code == 304;
    if (response.file_body) |file| {
        var stream_buffer: [4096]u8 = undefined;
        var body = try req.respondStreaming(&stream_buffer, .{
            .content_length = file.length,
            .respond_options = .{ .status = response.status, .version = req.head.version, .keep_alive = keep_alive, .extra_headers = headers[0..header_count] },
        });
        // HEAD must not touch file payload (nor force a synthetic length write).
        if (req.head.method == .HEAD) return body.http_protocol_output.flush();
        var chunk: [16 * 1024]u8 = undefined;
        var remaining = file.length;
        var offset = file.offset;
        while (remaining != 0) {
            const wanted: usize = @intCast(@min(remaining, chunk.len));
            const count = try file.handle.readPositionalAll(file.io, chunk[0..wanted], offset);
            if (count != wanted) return error.FileTruncated;
            try body.writer.writeAll(chunk[0..count]);
            remaining -= count;
            offset += count;
        }
        return body.end();
    }
    if (response.stream) |stream| {
        var stream_buffer: [4096]u8 = undefined;
        var body = try req.respondStreaming(&stream_buffer, .{
            .respond_options = .{
                .status = response.status,
                .version = req.head.version,
                .keep_alive = keep_alive,
                .extra_headers = headers[0..header_count],
                .transfer_encoding = if (req.head.version == .@"HTTP/1.0") .none else .chunked,
            },
        });
        if (req.head.method == .HEAD) return body.http_protocol_output.flush();
        var user_buffer: [4096]u8 = undefined;
        var flushing: FlushingWriter = .init(&body, &user_buffer);
        stream.write(stream.context, &flushing.interface) catch return error.StreamFailed;
        try flushing.commit();
        return body.end();
    }

    if (code == 204 or code == 304) return writeBodiless(req, response.status, keep_alive, headers[0..header_count]);
    try req.respond(if (no_body) "" else response.body, .{
        .status = response.status,
        .version = req.head.version,
        .keep_alive = keep_alive,
        .extra_headers = headers[0..header_count],
    });
}

/// A status that never has a body needs no `content-length` and leaves the
/// connection reusable.
fn writeBodiless(req: *std.http.Server.Request, status: http.Status, keep_alive: bool, headers: []const http.Header) !void {
    const out = req.server.out;
    try out.print("{s} {d} {s}\r\n", .{ @tagName(req.head.version), @backingInt(status), status.phrase() orelse "" });
    if (!keep_alive) {
        try out.writeAll("connection: close\r\n");
    } else if (req.head.version == .@"HTTP/1.0") {
        try out.writeAll("connection: keep-alive\r\n");
    }
    for (headers) |header| try out.print("{s}: {s}\r\n", .{ header.name, header.value });
    try out.writeAll("\r\n");
    try out.flush();
}

/// Makes `flush` in a stream callback reach the client: the std body writer
/// alone keeps bytes in its chunk buffer. It has a buffer of its own because
/// calls such as `writableSlice` and `writeInt` write into one.
const FlushingWriter = struct {
    body: *std.http.BodyWriter,
    interface: std.Io.Writer,

    fn init(body: *std.http.BodyWriter, buffer: []u8) FlushingWriter {
        return .{ .body = body, .interface = .{ .vtable = &.{ .drain = drain, .flush = flush }, .buffer = buffer } };
    }

    /// Hands buffered bytes to the body writer without sending them yet.
    fn commit(self: *FlushingWriter) std.Io.Writer.Error!void {
        try self.body.writer.writeAll(self.interface.buffered());
        self.interface.end = 0;
    }

    fn drain(writer: *std.Io.Writer, data: []const []const u8, splat: usize) std.Io.Writer.Error!usize {
        const self: *FlushingWriter = @alignCast(@fieldParentPtr("interface", writer));
        try self.commit();
        return self.body.writer.writeSplat(data, splat);
    }

    fn flush(writer: *std.Io.Writer) std.Io.Writer.Error!void {
        const self: *FlushingWriter = @alignCast(@fieldParentPtr("interface", writer));
        try self.commit();
        try self.body.writer.flush();
        try self.body.flush();
    }
};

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
    _ = try handleRequest(io, dispatcher, allocator, &http_server, options, true, &loop, null, null, null);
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
    return handleControlledConnection(io, dispatcher, allocator, input, output, options, null, null);
}

fn handleControlledConnection(
    io: ?std.Io,
    dispatcher: Dispatcher,
    allocator: std.mem.Allocator,
    input: *std.Io.Reader,
    output: *std.Io.Writer,
    options: Options,
    control: ?*DrainControl,
    token: ?*const cancellation.Token,
) !void {
    try options.validate();
    var http_server = std.http.Server.init(input, output);
    var loop = try http1.RequestLoop.init(options.max_requests_per_connection);
    while (true) {
        const force_close = options.max_requests_per_connection != null and
            loop.served + 1 >= options.max_requests_per_connection.?;
        const keep_alive = try handleRequest(io, dispatcher, allocator, &http_server, options, force_close, &loop, control, token, null);
        if (!keep_alive or (control != null and control.?.draining.load(.acquire))) break;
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
    control: ?*DrainControl,
    connection_token: ?*const cancellation.Token,
    owned: ?*connection.Connection,
) !bool {
    var scope = transport.RequestScope.init(allocator, io, options.request_timeout_ms, options.write_timeout_ms);
    defer scope.close();
    const token = connection_token orelse &scope.cancellation;
    try token.check();
    try scope.begin();
    // Caller-owned readers have no socket here; their owner bounds them.
    if (owned) |conn| conn.armReadDeadline();
    defer if (owned) |conn| conn.disarmReadDeadline();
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

    // The head is backed by std.http's transport buffer. Body reads may
    // invalidate that buffer, so body-bearing requests still copy target and
    // header bytes into the request arena. For the overwhelmingly common
    // bodyless request, keep those bytes borrowed and avoid the per-request
    // target/header allocations entirely.
    const body_follows = declared > 0 or req.head.transfer_encoding == .chunked;
    const target = if (body_follows) try a.dupe(u8, req.head.target) else req.head.target;
    var header_storage: [max_headers]http.Header = undefined;
    var request_header_count: usize = 0;
    var host_count: usize = 0;
    var length_count: usize = 0;
    var coding_count: usize = 0;
    var wants_close = false;
    var wants_keep_alive = false;
    var cursor = req.iterateHeaders();
    while (cursor.next()) |header| {
        if (request_header_count == options.max_headers) return writeErrorAndClose(&req, .request_header_fields_too_large, "Too many headers", options);
        if (!http.isToken(header.name) or !http.isHeaderValue(header.value))
            return writeErrorAndClose(&req, .bad_request, "Invalid header", options);
        if (std.ascii.eqlIgnoreCase(header.name, "host")) {
            host_count += 1;
            if (host_count > 1 or header.value.len == 0) return writeErrorAndClose(&req, .bad_request, "Invalid host", options);
        }
        // std accepts `+5`, `1_0` and unknown codings; a proxy may read those
        // differently, so only the exact forms pass.
        if (std.ascii.eqlIgnoreCase(header.name, "content-length")) {
            length_count += 1;
            for (header.value) |byte| if (!std.ascii.isDigit(byte))
                return writeErrorAndClose(&req, .bad_request, "Invalid content length", options);
        }
        if (std.ascii.eqlIgnoreCase(header.name, "transfer-encoding")) {
            coding_count += 1;
            if (coding_count > 1 or req.head.version != .@"HTTP/1.1" or !std.ascii.eqlIgnoreCase(header.value, "chunked"))
                return writeErrorAndClose(&req, .bad_request, "Invalid transfer encoding", options);
        }
        if (std.ascii.eqlIgnoreCase(header.name, "connection")) {
            var tokens = std.mem.splitScalar(u8, header.value, ',');
            while (tokens.next()) |raw| {
                const value = std.mem.trim(u8, raw, " \t");
                if (std.ascii.eqlIgnoreCase(value, "close")) wants_close = true;
                if (std.ascii.eqlIgnoreCase(value, "keep-alive")) wants_keep_alive = true;
            }
        }
        header_storage[request_header_count] = .{
            .name = if (body_follows) try a.dupe(u8, header.name) else header.name,
            .value = if (body_follows) try a.dupe(u8, header.value) else header.value,
        };
        request_header_count += 1;
    }
    if (req.head.version == .@"HTTP/1.1" and host_count != 1)
        return writeErrorAndClose(&req, .bad_request, "Host required", options);
    if (length_count > 1 or (length_count != 0 and coding_count != 0))
        return writeErrorAndClose(&req, .bad_request, "Ambiguous framing", options);
    if (coding_count != 0 and !req.head.method.requestHasBody())
        return writeErrorAndClose(&req, .bad_request, "Body unsupported for method", options);
    req.head.keep_alive = !wants_close and (req.head.version == .@"HTTP/1.1" or wants_keep_alive);

    var request = http.Request.init(req.head.method, target, header_storage[0..request_header_count], "") catch
        return writeErrorAndClose(&req, .bad_request, "Invalid request target", options);
    const handshake = http.websocket.parse(request, req.head.version == .@"HTTP/1.1", declared != 0 or req.head.transfer_encoding != .none or req.head.expect != null) catch |err| {
        if (err == error.UnsupportedVersion) {
            try req.respond("WebSocket version 13 required", .{
                .status = .upgrade_required,
                .keep_alive = false,
                .extra_headers = &.{.{ .name = "sec-websocket-version", .value = "13" }},
            });
            if (options.observability) |hooks| if (hooks.metrics) |metrics| metrics.observe(426, 0);
            return false;
        }
        return writeErrorAndClose(&req, if (err == error.UnsupportedUpgrade) .not_implemented else .bad_request, "Invalid or unsupported upgrade", options);
    };
    var request_id_buffer: [32]u8 = undefined;
    const request_id = if (options.observability) |hooks| hooks.nextRequestId(&request_id_buffer) else "";
    request.request_id = request_id;
    if (owned) |conn| request.peer = conn.owner.stream.socket.address;
    if (observability.parseTraceParent(request.header("traceparent") orelse "")) |trace| {
        request.trace_id = trace.trace_id;
        request.span_id = trace.span_id;
    }
    // The body is owned here, outside the request arena, so that it grows with
    // the bytes received instead of what the head announced.
    var body: std.ArrayList(u8) = .empty;
    defer body.deinit(allocator);
    const chunked = req.head.transfer_encoding == .chunked;
    if (declared > 0 or chunked) {
        const expected = req.head.expect != null;
        try req.writeExpectContinue();
        if (expected) try req.server.out.flush();
        const input = req.server.reader.in;
        const received = if (chunked)
            request_body.readChunked(input, allocator, options.max_body_bytes)
        else
            request_body.readLength(input, allocator, @intCast(declared));
        body = received catch |err| return switch (err) {
            error.BodyTooLarge => writeErrorAndClose(&req, .payload_too_large, "Request body too large", options),
            error.InvalidChunk => writeErrorAndClose(&req, .bad_request, "Invalid chunked body", options),
            error.EndOfStream, error.ReadFailed => writeErrorAndClose(&req, .bad_request, "Incomplete request body", options),
            error.OutOfMemory => error.OutOfMemory,
        };
        request.body = body.items;
    }
    // The request has been consumed in full. Telling std so keeps it from
    // reading a body again when it serializes the response.
    req.server.reader.state = .ready;
    // The request is complete; an upgraded session must not inherit it.
    if (owned) |conn| conn.disarmReadDeadline();

    try token.check();
    var candidate = blk: {
        // A handler slot is held for dispatch only, never while the runtime
        // waits on the peer. The wait itself is bounded and cancellation-aware
        // so a full handler pool cannot outlive this request's deadline.
        var handler_slot_acquired = false;
        if (control) |drain| {
            try waitForHandlerSlot(drain, &scope, token);
            handler_slot_acquired = true;
        }
        defer if (handler_slot_acquired) control.?.handler_slots.post(control.?.io);
        try token.check();
        try scope.dispatch();
        break :blk dispatcher.call(a, request, token, &scope.deadline, io);
    };
    var candidate_owned = true;
    defer if (candidate_owned) candidate.deinit();
    try token.check();
    const rejected = !responseValid(candidate, options);
    var response: http.Response = undefined;
    if (rejected) {
        // A malformed response is replaced, so its stream owner must be
        // released before the replacement is serialized.
        candidate.deinit();
        candidate_owned = false;
        response = http.Response.text("Internal server error").withStatus(.internal_server_error);
    } else {
        response = candidate;
    }
    try scope.write();
    if (response.websocket_upgrade) |upgrade| {
        const validated = handshake orelse return writeErrorAndClose(&req, .bad_request, "WebSocket handshake required", options);
        validated.authorize(upgrade) catch |err| {
            return writeErrorAndClose(&req, if (err == error.OriginDenied) .forbidden else .bad_request, "WebSocket policy denied", options);
        };
        if (control != null and control.?.draining.load(.acquire))
            return writeErrorAndClose(&req, .service_unavailable, "Server draining", options);
        var extra: [max_response_headers + 2]http.Header = undefined;
        @memcpy(extra[0..response.headers.len], response.headers);
        var header_count = response.headers.len;
        if (upgrade.subprotocol) |protocol| {
            extra[header_count] = .{ .name = "sec-websocket-protocol", .value = protocol };
            header_count += 1;
        }
        if (request_id.len != 0) {
            extra[header_count] = .{ .name = "x-request-id", .value = request_id };
            header_count += 1;
        }
        const socket = try req.respondWebSocket(.{ .key = validated.key, .extra_headers = extra[0..header_count] });
        try socket.output.flush();
        if (options.observability) |hooks| {
            hooks.record(.{ .request_id = request_id, .method = @tagName(request.method), .path = request.path, .trace_id = request.trace_id, .span_id = request.span_id, .status = 101, .duration_ns = 0 });
        }
        // Hand over the original buffered stream, including bytes already
        // received after the HTTP head. No HTTP dispatch may resume afterward.
        try upgrade.run(upgrade.context, socket.input, socket.output);
        try socket.output.flush();
        return false;
    }
    const response_plan = try loop.planResponse(.{
        .version = if (req.head.version == .@"HTTP/1.1") .http_1_1 else .http_1_0,
        .connection_close = !req.head.keep_alive,
        .connection_keep_alive = req.head.keep_alive,
    }, .{
        .status = @backingInt(response.status),
        .body_length = if (response.file_body) |file| file.length else if (response.stream == null) response.body.len else null,
        .streaming = response.stream != null,
        .force_close = force_close or rejected or handshake != null or !options.keep_alive or
            (control != null and control.?.draining.load(.acquire)),
    });
    // writeResponse owns the response resources for every serialization outcome,
    // including HEAD, cancellation and writer failure. The candidate remains
    // owned here until the last operation that can fail before serialization.
    candidate_owned = false;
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

const handler_slot_poll_timeout: std.Io.Timeout = .{ .duration = .{
    .raw = .{ .nanoseconds = 10 * std.time.ns_per_ms },
    .clock = .awake,
} };

/// Waits for a bounded handler permit without losing the request cancellation
/// and deadline contracts. `std.Io.Semaphore.waitUncancelable` cannot observe a
/// request token, so short timed waits are used to re-check both boundaries.
fn waitForHandlerSlot(
    drain: *DrainControl,
    scope: *const transport.RequestScope,
    token: *const cancellation.Token,
) !void {
    while (true) {
        try token.check();
        try scope.check();
        drain.handler_slots.waitTimeout(drain.io, handler_slot_poll_timeout) catch |err| switch (err) {
            error.Timeout => continue,
            error.Canceled => return error.Canceled,
        };

        // A cancellation/deadline can race with the permit signal. Never keep
        // a permit that the request is no longer allowed to use.
        if (token.isCanceled()) {
            drain.handler_slots.post(drain.io);
            return error.Canceled;
        }
        scope.check() catch |err| {
            drain.handler_slots.post(drain.io);
            return err;
        };
        return;
    }
}

const idle_grace_ms = 250;

const DrainControl = struct {
    io: std.Io,
    mutex: std.Io.Mutex = .init,
    first: ?*ConnectionTask = null,
    draining: std.atomic.Value(bool) = .init(false),
    /// Bounds concurrent handler execution across connection threads.
    handler_slots: std.Io.Semaphore,

    fn add(self: *DrainControl, task: *ConnectionTask) void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        task.prev = null;
        task.next = self.first;
        if (self.first) |first| first.prev = task;
        self.first = task;
    }

    fn remove(self: *DrainControl, task: *ConnectionTask) void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        if (task.prev) |prev| prev.next = task.next else self.first = task.next;
        if (task.next) |next| next.prev = task.prev;
    }

    fn cancelAll(self: *DrainControl) void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        var cursor = self.first;
        while (cursor) |task| : (cursor = task.next) {
            task.token.cancel();
            task.owned.cancel();
        }
    }

    // Runs on the serve owner thread, leaving worker/context lifetime intact.
    fn drain(self: *DrainControl, pool: *concurrent.Pool, idle: ?*parker.Parker, timeout_ms: ?u64) void {
        self.draining.store(true, .release);
        const until = if (timeout_ms) |ms| deadline.Deadline.fromMilliseconds(self.io, ms) else null;
        var expired = false;
        // Parked connections still need the pool, so admission stays open until
        // every one of them has been handed over or has expired.
        // A silent connection must not hold shutdown for its whole read
        // timeout, so parked ones get only a short grace to start a request.
        if (idle) |waiting| {
            const grace = deadline.Deadline.fromMilliseconds(self.io, idle_grace_ms);
            while (waiting.pending() != 0 and !grace.isExpired(self.io)) {
                if (until) |limit| if (limit.isExpired(self.io)) break;
                std.Io.sleep(self.io, .fromMilliseconds(5), .awake) catch break;
            }
            waiting.stop();
        }
        pool.shutdown(.drain);
        if (until) |limit| {
            while (true) {
                const stats = pool.stats();
                if (!expired and stats.queued == 0 and stats.active == 0) break;
                if (expired or limit.isExpired(self.io)) {
                    self.cancelAll();
                    pool.shutdown(.cancel_pending);
                    break;
                }
                std.Io.sleep(self.io, .fromMilliseconds(5), .awake) catch {
                    expired = true;
                };
            }
        }
        pool.join() catch unreachable;
    }
};

test "handler slot wait honors the request deadline" {
    const io = std.testing.io;
    var drain: DrainControl = .{ .io = io, .handler_slots = .{ .permits = 0 } };
    var scope = transport.RequestScope.init(std.testing.allocator, io, 30, null);
    var token = cancellation.Token{};

    try std.testing.expectError(error.Timeout, waitForHandlerSlot(&drain, &scope, &token));
}

test "handler slot wait observes cancellation while the pool is full" {
    const io = std.testing.io;
    var drain: DrainControl = .{ .io = io, .handler_slots = .{ .permits = 0 } };
    var scope = transport.RequestScope.init(std.testing.allocator, io, null, null);
    var token = cancellation.Token{};
    const Canceler = struct {
        fn run(value: *cancellation.Token) void {
            std.Io.sleep(std.testing.io, .fromMilliseconds(20), .awake) catch {};
            value.cancel();
        }
    };
    const thread = try std.Thread.spawn(.{}, Canceler.run, .{&token});
    defer thread.join();

    try std.testing.expectError(error.Canceled, waitForHandlerSlot(&drain, &scope, &token));
}

const ConnectionTask = struct {
    io: std.Io,
    allocator: std.mem.Allocator,
    owned: connection.Connection,
    dispatcher: Dispatcher,
    options: Options,
    control: *DrainControl,
    reader: connection.Reader,
    writer: connection.Writer,
    http_server: std.http.Server,
    loop: http1.RequestLoop,
    requeue_after_run: bool = false,
    park_after_run: bool = false,
    pool: *concurrent.Pool,
    idle: ?*parker.Parker,
    idle_node: parker.Node = .{},
    token: cancellation.Token = .{},
    prev: ?*ConnectionTask = null,
    next: ?*ConnectionTask = null,

    fn work(self: *ConnectionTask) concurrent.Task {
        return .{ .context = @ptrCast(self), .run = runConnection, .destroy = releaseConnection, .requeue = requeueConnection };
    }

    /// Hands the connection to the parker; `false` leaves it with the caller.
    fn park(self: *ConnectionTask) bool {
        const waiting = self.idle orelse return false;
        return waiting.park(&self.idle_node, self.owned.owner.stream.socket.handle);
    }
};

fn parkedReady(_: *anyopaque, node: *parker.Node) bool {
    const task: *ConnectionTask = @fieldParentPtr("idle_node", node);
    task.pool.trySubmit(task.work()) catch |err| switch (err) {
        error.QueueFull => return false,
        else => destroyConnection(task),
    };
    return true;
}

fn parkedDrop(_: *anyopaque, node: *parker.Node) void {
    const task: *ConnectionTask = @fieldParentPtr("idle_node", node);
    if (task.options.observability) |hooks| {
        if (hooks.metrics) |metrics| metrics.recordTimeout();
    }
    destroyConnection(task);
}

fn runConnection(raw: *anyopaque) void {
    const task: *ConnectionTask = @ptrCast(@alignCast(raw));
    const force_close = task.options.max_requests_per_connection != null and
        task.loop.served + 1 >= task.options.max_requests_per_connection.?;
    const keep_alive = handleRequest(task.io, task.dispatcher, task.allocator, &task.http_server, task.options, force_close, &task.loop, task.control, &task.token, &task.owned) catch |err| {
        if (err == error.Timeout or (if (task.reader.last_error) |e| e == error.Timeout else false) or (if (task.writer.last_error) |e| e == error.Timeout else false)) {
            if (task.options.observability) |hooks| {
                if (hooks.metrics) |metrics| metrics.recordTimeout();
            }
        }
        if (task.reader.last_error) |read_err| {
            std.log.debug("HTTP connection ended: {s} (socket read: {s})", .{ @errorName(err), @errorName(read_err) });
        } else if (task.writer.last_error) |write_err| {
            std.log.debug("HTTP connection ended: {s} (socket write: {s})", .{ @errorName(err), @errorName(write_err) });
        } else {
            std.log.debug("HTTP connection ended: {s}", .{@errorName(err)});
        }
        return;
    };
    task.requeue_after_run = keep_alive and !task.control.draining.load(.acquire);
}

fn requeueConnection(raw: *anyopaque) ?concurrent.Task {
    const task: *ConnectionTask = @ptrCast(@alignCast(raw));
    if (!task.requeue_after_run) return null;
    task.requeue_after_run = false;
    // Bytes already read will never make the socket readable again.
    if (task.idle != null and task.reader.interface.bufferedLen() == 0) {
        task.park_after_run = true;
        return null;
    }
    return task.work();
}

/// Runs when the pool is done with a task: the connection is parked until its
/// next request, or closed.
fn releaseConnection(raw: *anyopaque) void {
    const task: *ConnectionTask = @ptrCast(@alignCast(raw));
    if (!task.park_after_run) return destroyConnection(task);
    task.park_after_run = false;
    // Once parked, another thread may already own the task.
    if (task.park()) return;
    task.pool.trySubmit(task.work()) catch destroyConnection(task);
}

fn destroyConnection(raw: *anyopaque) void {
    const task: *ConnectionTask = @ptrCast(@alignCast(raw));
    if (task.options.observability) |hooks| {
        if (hooks.metrics) |metrics| metrics.recordConnectionFinished();
    }
    task.control.remove(task);
    task.owned.close();
    task.allocator.destroy(task);
}

fn logListenFailure(address: std.Io.net.IpAddress, err: anyerror) void {
    const hint = if (builtin.os.tag == .windows)
        "Check that no other process uses the port. Windows also reserves ranges: netsh interface ipv4 show excludedportrange protocol=tcp"
    else
        "Check that no other process uses the port and that you may bind it (ports below 1024 need privileges).";
    const format = "cannot listen on {f}: error.{s}. {s}";
    if (builtin.is_test) std.log.debug(format, .{ address, @errorName(err), hint }) else std.log.err(format, .{ address, @errorName(err), hint });
}

/// Opens the requested port, or the next free one within `attempts`. The error
/// returned after the last attempt is that attempt's.
fn listenFrom(address: std.Io.net.IpAddress, backlog: u31, attempts: u16) listening.Error!std.Io.net.Server {
    var candidate = address;
    var remaining = attempts;
    while (true) {
        return listening.listenWithBacklog(candidate, backlog) catch |err| {
            // Windows answers AccessDenied for reserved and some taken ports.
            const taken = err == error.AddressInUse or err == error.AccessDenied;
            const port = candidate.getPort();
            remaining -= 1;
            if (!taken or remaining == 0 or port == 0 or port == std.math.maxInt(u16)) return err;
            candidate.setPort(port + 1);
            const format = "port {d} is not available, trying {d}";
            if (builtin.is_test) std.log.debug(format, .{ port, port + 1 }) else std.log.warn(format, .{ port, port + 1 });
            continue;
        };
    }
}

fn listenerBacklog(options: Options) u31 {
    // The accept loop owns the pending connection budget separately from the
    // worker pool. Cover both active connection threads and tasks waiting in
    // the bounded queue, while preserving the standard minimum backlog.
    const max_backlog: usize = std.math.maxInt(u31);
    const queue = @min(options.queue_capacity, max_backlog);
    const worker = @min(options.connection_threads, max_backlog);
    const combined = if (worker > max_backlog - queue) max_backlog else worker + queue;
    return @intCast(@max(@as(usize, std.Io.net.default_kernel_backlog), combined));
}

fn transientAcceptError(err: anyerror) bool {
    return switch (err) {
        error.ConnectionAborted, error.ProcessFdQuotaExceeded, error.SystemFdQuotaExceeded, error.SystemResources => true,
        else => false,
    };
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

fn releaseListener(io: std.Io, listener: *std.Io.net.Server, shutdown: ?*ShutdownController) void {
    const already_closed = if (shutdown) |controller| controller.detach(listener) else false;
    if (!already_closed) listening.close(io, listener);
}

/// Serves until the connection limit is reached or `shutdown.request()` is
/// called. Shutdown stops the listener, rejects new accepts, drains accepted
/// tasks and joins workers before returning. On drain timeout queued connections
/// are disposed, socket I/O is interrupted and active request tokens canceled.
/// Uncooperative user code is never killed; the supervisor owns a hard process limit.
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
    var listener = listenFrom(address, listenerBacklog(options), options.port_attempts) catch |err| {
        if (options.health) |state| state.markFailed();
        logListenFailure(address, err);
        return err;
    };
    var listener_released = false;
    defer {
        if (!listener_released) releaseListener(io, &listener, shutdown);
        if (options.health) |state| state.markStopped();
    }
    if (shutdown) |controller| controller.attach(&listener);

    var pool = try concurrent.Pool.init(io, allocator, .{
        .worker_count = @max(options.max_workers, options.connection_threads),
        .queue_capacity = options.queue_capacity,
        // Zig commits the whole requested size up front on Windows; commit a
        // little there and let the stack grow into the executable's reserve.
        .thread_stack_size = if (builtin.os.tag == .windows) 256 * 1024 else std.Thread.SpawnConfig.default_stack_size,
    });
    defer pool.deinit();
    try pool.start();
    var drain_control: DrainControl = .{ .io = io, .handler_slots = .{ .permits = options.max_workers } };
    var parker_storage: parker.Parker = undefined;
    var idle: ?*parker.Parker = null;
    if (parker.supported and options.max_idle_connections != 0) {
        parker_storage = try parker.Parker.init(io, .{ .context = @ptrCast(&drain_control), .ready = parkedReady, .drop = parkedDrop }, .{
            .capacity = options.max_idle_connections,
            .timeout_ms = options.request_timeout_ms,
        });
        errdefer parker_storage.deinit();
        try parker_storage.start();
        idle = &parker_storage;
    }
    // Declared before the drain so it outlives every user of the parker.
    defer if (idle) |waiting| waiting.deinit();
    if (options.health) |state| state.markReady();
    if (options.on_listening) |announce| announce(listener.socket.address);
    defer {
        if (options.health) |state| state.markDraining();
        if (shutdown) |controller| controller.requested.store(true, .release);
        releaseListener(io, &listener, shutdown);
        listener_released = true;
        drain_control.drain(&pool, idle, options.shutdown_timeout_ms);
    }

    var accepted: usize = 0;
    while (!((shutdown != null and shutdown.?.isRequested()) or
        (options.max_connections != null and accepted >= options.max_connections.?)))
    {
        const stream = listener.accept(io) catch |err| {
            if (shutdown != null and shutdown.?.isRequested()) return;
            if (!transientAcceptError(err)) return err;
            // Running out of descriptors or a peer resetting early must not
            // stop the server.
            std.log.warn("accept failed, retrying: {s}", .{@errorName(err)});
            try std.Io.sleep(io, .fromMilliseconds(50), .awake);
            continue;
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
        task.* = .{
            .io = io,
            .allocator = allocator,
            .owned = connection.Connection.init(io, stream, .{
                .read_timeout = connection.timeoutFromMilliseconds(options.request_timeout_ms),
                .write_timeout = connection.timeoutFromMilliseconds(options.write_timeout_ms),
            }),
            .dispatcher = dispatcher,
            .options = options,
            .control = &drain_control,
            .pool = &pool,
            .idle = idle,
            .reader = undefined,
            .writer = undefined,
            .http_server = undefined,
            .loop = undefined,
        };
        if (options.observability) |hooks| {
            if (hooks.metrics) |metrics| metrics.recordConnectionStarted();
        }
        task.reader = task.owned.reader();
        task.writer = task.owned.writer();
        task.http_server = std.http.Server.init(&task.reader.interface, &task.writer.interface);
        task.loop = http1.RequestLoop.init(options.max_requests_per_connection) catch |err| {
            if (options.observability) |hooks| {
                if (hooks.metrics) |metrics| metrics.recordConnectionFinished();
            }
            task.owned.close();
            allocator.destroy(task);
            return err;
        };
        drain_control.add(task);
        if (task.park()) continue;
        pool.trySubmit(task.work()) catch {
            if (options.observability) |hooks| {
                if (hooks.metrics) |metrics| {
                    metrics.recordQueueRejection();
                    metrics.setQueuedTasks(pool.stats().queued);
                }
            }
            destroyConnection(task);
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

const InvalidStreamState = struct { released: usize = 0 };

fn invalidStreamRelease(context: *anyopaque) void {
    const state: *InvalidStreamState = @ptrCast(@alignCast(context));
    state.released += 1;
}

fn invalidStreamWrite(_: *anyopaque, _: *std.Io.Writer) anyerror!void {}

fn invalidStreamDispatch(
    context: *anyopaque,
    _: std.mem.Allocator,
    _: http.Request,
    _: *const cancellation.Token,
    _: *const deadline.Deadline,
    _: ?std.Io,
) http.Response {
    return .{
        .status = .no_content,
        .stream = .{
            .context = context,
            .write = invalidStreamWrite,
            .deinit = invalidStreamRelease,
        },
    };
}

fn failingStreamWrite(_: *anyopaque, _: *std.Io.Writer) anyerror!void {
    return error.IntentionalStreamFailure;
}

fn failingStreamDispatch(
    context: *anyopaque,
    _: std.mem.Allocator,
    _: http.Request,
    _: *const cancellation.Token,
    _: *const deadline.Deadline,
    _: ?std.Io,
) http.Response {
    return http.Response.streaming("text/plain", .{
        .context = context,
        .write = failingStreamWrite,
        .deinit = invalidStreamRelease,
    });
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

test "a taken port moves to the next free one only when allowed" {
    const io = std.testing.io;
    var first = try listening.listen(.{ .ip4 = .loopback(0) });
    defer listening.close(io, &first);
    const taken = first.socket.address;
    if (listenFrom(taken, 1, 1)) |value| {
        var shared = value;
        listening.close(io, &shared);
        return error.PortWasShared;
    } else |err| try std.testing.expect(err == error.AddressInUse or err == error.AccessDenied);
    var next = try listenFrom(taken, 1, 32);
    defer listening.close(io, &next);
    try std.testing.expect(next.socket.address.getPort() > taken.getPort());
}

test "listener backlog covers connection threads and queued admission" {
    try std.testing.expectEqual(@as(u31, 384), listenerBacklog(.{ .connection_threads = 128, .queue_capacity = 256 }));
    try std.testing.expectEqual(@as(u31, std.Io.net.default_kernel_backlog), listenerBacklog(.{ .connection_threads = 1, .queue_capacity = 1 }));
}

test "runtime options reject an overflowing chunked body sentinel" {
    try std.testing.expectError(error.InvalidBodyLimit, (Options{ .max_body_bytes = std.math.maxInt(usize) }).validate());
}

test "invalid replaced streaming response is released before serialization" {
    var state = InvalidStreamState{};
    const dispatcher: Dispatcher = .{ .context = @ptrCast(&state), .dispatch = invalidStreamDispatch };
    var reader = std.Io.Reader.fixed("GET / HTTP/1.1\r\nHost: localhost\r\n\r\n");
    var output = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer output.deinit();
    try handleOne(dispatcher, std.testing.allocator, &reader, &output.writer, .{});
    try std.testing.expectEqual(@as(usize, 1), state.released);
    try std.testing.expect(std.mem.find(u8, output.written(), "500 Internal Server Error") != null);
}

test "a stream callback may write through the buffer" {
    const Writer = struct {
        fn write(_: *anyopaque, writer: *std.Io.Writer) anyerror!void {
            @memcpy(try writer.writableSlice(4), "abcd");
            try writer.writeInt(u8, 'e', .big);
            try writer.flush();
            try writer.writeAll("tail");
        }
        fn dispatch(_: *anyopaque, _: std.mem.Allocator, _: http.Request, _: *const cancellation.Token, _: *const deadline.Deadline, _: ?std.Io) http.Response {
            return http.Response.streaming("text/plain", .{ .context = undefined, .write = write });
        }
    };
    var context: u8 = 0;
    var reader = std.Io.Reader.fixed("GET / HTTP/1.1\r\nHost: localhost\r\n\r\n");
    var output = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer output.deinit();
    try handleOne(.{ .context = @ptrCast(&context), .dispatch = Writer.dispatch }, std.testing.allocator, &reader, &output.writer, .{});
    try std.testing.expect(std.mem.find(u8, output.written(), "abcde") != null);
    try std.testing.expect(std.mem.find(u8, output.written(), "tail") != null);
}

test "streaming callback failure releases its response owner" {
    var state = InvalidStreamState{};
    const dispatcher: Dispatcher = .{ .context = @ptrCast(&state), .dispatch = failingStreamDispatch };
    var reader = std.Io.Reader.fixed("GET / HTTP/1.1\r\nHost: localhost\r\n\r\n");
    var output = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer output.deinit();
    try std.testing.expectError(error.StreamFailed, handleOne(dispatcher, std.testing.allocator, &reader, &output.writer, .{}));
    try std.testing.expectEqual(@as(usize, 1), state.released);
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
    const address = std.Io.net.IpAddress{ .ip4 = .unspecified(0) };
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
    defer {
        controller.request();
        thread.join();
    }
    for (0..1000) |_| {
        if (health_state.snapshot().status == .ready) break;
        try std.Io.sleep(std.testing.io, .fromMilliseconds(2), .awake);
    }
    try std.testing.expectEqual(health.Status.ready, health_state.snapshot().status);
    controller.request();
    try state.done.waitTimeout(std.testing.io, connection.timeoutFromMilliseconds(3000));
    try std.testing.expect(state.result == null);
    try std.testing.expectEqual(health.Status.stopped, health_state.snapshot().status);
}

const DrainFixture = struct {
    controller: *ShutdownController,
    entered: std.Io.Event = .unset,
    release: std.atomic.Value(bool) = .init(false),
    canceled: std.atomic.Value(bool) = .init(false),
    done: std.Io.Event = .unset,
    result: ?anyerror = null,
    budget_ms: u64,
    request_timeout_ms: ?u64 = null,
    running: std.atomic.Value(usize) = .init(0),
    connection_threads: usize = core_config.default_connection_threads,

    fn dispatch(raw: *anyopaque, _: std.mem.Allocator, _: http.Request, token: *const cancellation.Token, _: *const deadline.Deadline, io: ?std.Io) http.Response {
        const fixture: *DrainFixture = @ptrCast(@alignCast(raw));
        _ = fixture.running.fetchAdd(1, .acq_rel);
        defer _ = fixture.running.fetchSub(1, .acq_rel);
        fixture.entered.set(io.?);
        while (!fixture.release.load(.acquire)) {
            if (token.isCanceled()) {
                fixture.canceled.store(true, .release);
                return http.Response.text("canceled");
            }
            std.Io.sleep(io.?, .fromMilliseconds(2), .awake) catch return http.Response.text("interrupted");
        }
        return http.Response.text("finished");
    }

    fn serveFixture(fixture: *DrainFixture) void {
        const io = fixture.controller.io;
        serveWithShutdown(io, std.testing.allocator, .{ .ip4 = .loopback(0) }, .{
            .context = fixture,
            .dispatch = dispatch,
        }, .{
            .max_workers = 1,
            .queue_capacity = 2,
            .shutdown_timeout_ms = fixture.budget_ms,
            .request_timeout_ms = fixture.request_timeout_ms,
            .connection_threads = fixture.connection_threads,
        }, fixture.controller) catch |err| {
            fixture.result = err;
        };
        fixture.done.set(io);
    }

    fn connect(fixture: *DrainFixture) !std.Io.net.Stream {
        const io = fixture.controller.io;
        for (0..500) |_| {
            if (fixture.controller.boundAddress()) |address| return address.connect(io, .{ .mode = .stream });
            try std.Io.sleep(io, .fromMilliseconds(2), .awake);
        }
        return error.ListenerNotReady;
    }
};

test "drain closes admission and lets an active response finish" {
    const io = std.testing.io;
    var controller = ShutdownController.init(io);
    var fixture: DrainFixture = .{ .controller = &controller, .budget_ms = 2000 };
    const thread = try std.Thread.spawn(.{}, DrainFixture.serveFixture, .{&fixture});
    defer {
        fixture.release.store(true, .release);
        controller.request();
        thread.join();
    }
    const peer = try fixture.connect();
    defer peer.close(io);
    var write_buffer: [256]u8 = undefined;
    var writer = peer.writer(io, &write_buffer);
    try writer.interface.writeAll("GET / HTTP/1.1\r\nHost: localhost\r\n\r\n");
    try writer.interface.flush();
    try fixture.entered.waitTimeout(io, connection.timeoutFromMilliseconds(2000));
    controller.request();
    fixture.release.store(true, .release);
    try fixture.done.waitTimeout(io, connection.timeoutFromMilliseconds(3000));
    try std.testing.expect(fixture.result == null);
    try std.testing.expect(!fixture.canceled.load(.acquire));
    var read_buffer: [256]u8 = undefined;
    var reader = peer.reader(io, &read_buffer);
    const received = try reader.interface.readAllocShort(std.testing.allocator, 1024);
    defer std.testing.allocator.free(received);
    try std.testing.expect(std.mem.endsWith(u8, received, "finished"));
}

test "drain deadline cancels cooperative handler and disposes queued connection" {
    const io = std.testing.io;
    var controller = ShutdownController.init(io);
    var fixture: DrainFixture = .{ .controller = &controller, .budget_ms = 50 };
    const thread = try std.Thread.spawn(.{}, DrainFixture.serveFixture, .{&fixture});
    defer {
        fixture.release.store(true, .release);
        controller.request();
        thread.join();
    }
    const peer = try fixture.connect();
    defer peer.close(io);
    var write_buffer: [256]u8 = undefined;
    var writer = peer.writer(io, &write_buffer);
    try writer.interface.writeAll("GET / HTTP/1.1\r\nHost: localhost\r\n\r\n");
    try writer.interface.flush();
    try fixture.entered.waitTimeout(io, connection.timeoutFromMilliseconds(2000));
    // Keep another accepted connection idle behind the active handler.
    const queued = try fixture.connect();
    defer queued.close(io);
    controller.request();
    try fixture.done.waitTimeout(io, connection.timeoutFromMilliseconds(3000));
    try std.testing.expect(fixture.result == null);
    try std.testing.expect(fixture.canceled.load(.acquire));
}

test "request read deadline is absolute and releases the worker from a trickling peer" {
    const io = std.testing.io;
    var controller = ShutdownController.init(io);
    var fixture: DrainFixture = .{ .controller = &controller, .budget_ms = 2000, .request_timeout_ms = 300 };
    fixture.release.store(true, .release);
    const thread = try std.Thread.spawn(.{}, DrainFixture.serveFixture, .{&fixture});
    defer {
        controller.request();
        thread.join();
    }
    const slow = try fixture.connect();
    defer slow.close(io);
    var write_buffer: [64]u8 = undefined;
    var writer = slow.writer(io, &write_buffer);
    try writer.interface.writeAll("GET / HTTP/1.1\r\nHost: localhost\r\nX-Slow: ");
    try writer.interface.flush();
    // Each byte arrives well inside the timeout; only an absolute deadline can
    // end this request before the loop does.
    var server_closed = false;
    for (0..30) |_| {
        try std.Io.sleep(io, .fromMilliseconds(100), .awake);
        writer.interface.writeAll("a") catch {
            server_closed = true;
            break;
        };
        writer.interface.flush() catch {
            server_closed = true;
            break;
        };
    }
    try std.testing.expect(server_closed);
}

test "socket I/O is bounded by default" {
    try std.testing.expect((Options{}).request_timeout_ms != null);
    try std.testing.expect((Options{}).write_timeout_ms != null);
    const configured = Options.fromConfig(.{});
    try std.testing.expect(configured.request_timeout_ms != null);
    try std.testing.expect(configured.write_timeout_ms != null);
}

test "stalled connections do not take handler slots from other requests" {
    const io = std.testing.io;
    var controller = ShutdownController.init(io);
    var fixture: DrainFixture = .{ .controller = &controller, .budget_ms = 100 };
    fixture.release.store(true, .release);
    const thread = try std.Thread.spawn(.{}, DrainFixture.serveFixture, .{&fixture});
    defer {
        controller.request();
        thread.join();
    }
    var stalled: [8]std.Io.net.Stream = undefined;
    var opened: usize = 0;
    defer for (stalled[0..opened]) |peer| peer.close(io);
    for (&stalled, 0..) |*peer, index| {
        peer.* = try fixture.connect();
        opened += 1;
        // Half stay silent, half stop inside the request head.
        if (index % 2 == 0) continue;
        var buffer: [64]u8 = undefined;
        var writer = peer.writer(io, &buffer);
        try writer.interface.writeAll("GET / HTTP/1.1\r\nHo");
        try writer.interface.flush();
    }
    const peer = try fixture.connect();
    defer peer.close(io);
    var write_buffer: [128]u8 = undefined;
    var writer = peer.writer(io, &write_buffer);
    try writer.interface.writeAll("GET / HTTP/1.1\r\nHost: localhost\r\n\r\n");
    try writer.interface.flush();
    // The single handler slot must be free although eight peers are stalled.
    try fixture.entered.waitTimeout(io, connection.timeoutFromMilliseconds(2000));
}

test "silent peers that ignore the close are released at the read deadline" {
    const io = std.testing.io;
    var controller = ShutdownController.init(io);
    var fixture: DrainFixture = .{ .controller = &controller, .budget_ms = 100, .request_timeout_ms = 200, .connection_threads = 1 };
    fixture.release.store(true, .release);
    const thread = try std.Thread.spawn(.{}, DrainFixture.serveFixture, .{&fixture});
    defer {
        controller.request();
        thread.join();
    }
    // These peers never close, so only the server can free its single thread.
    const silent = try fixture.connect();
    defer silent.close(io);
    const peer = try fixture.connect();
    defer peer.close(io);
    var write_buffer: [128]u8 = undefined;
    var writer = peer.writer(io, &write_buffer);
    try writer.interface.writeAll("GET / HTTP/1.1\r\nHost: localhost\r\n\r\n");
    try writer.interface.flush();
    try fixture.entered.waitTimeout(io, connection.timeoutFromMilliseconds(3000));
}

test "handlers never run concurrently beyond max_workers" {
    const io = std.testing.io;
    var controller = ShutdownController.init(io);
    var fixture: DrainFixture = .{ .controller = &controller, .budget_ms = 2000 };
    const thread = try std.Thread.spawn(.{}, DrainFixture.serveFixture, .{&fixture});
    defer {
        fixture.release.store(true, .release);
        controller.request();
        thread.join();
    }
    var peers: [3]std.Io.net.Stream = undefined;
    var opened: usize = 0;
    defer for (peers[0..opened]) |peer| peer.close(io);
    for (&peers) |*peer| {
        peer.* = try fixture.connect();
        opened += 1;
        var buffer: [128]u8 = undefined;
        var writer = peer.writer(io, &buffer);
        try writer.interface.writeAll("GET / HTTP/1.1\r\nHost: localhost\r\n\r\n");
        try writer.interface.flush();
    }
    try fixture.entered.waitTimeout(io, connection.timeoutFromMilliseconds(2000));
    try std.Io.sleep(io, .fromMilliseconds(100), .awake);
    try std.testing.expectEqual(@as(usize, 1), fixture.running.load(.acquire));
}

fn sendRequests(peer: std.Io.net.Stream, count: usize) !void {
    var buffer: [256]u8 = undefined;
    var writer = peer.writer(std.testing.io, &buffer);
    for (0..count) |_| try writer.interface.writeAll("GET / HTTP/1.1\r\nHost: localhost\r\n\r\n");
    try writer.interface.flush();
}

fn expectResponses(reader: *std.Io.Reader, count: usize) !void {
    while (std.mem.count(u8, reader.buffered(), "finished") < count) try reader.fillMore();
    reader.tossBuffered();
}

test "silent connections do not hold connection threads" {
    if (!parker.supported) return error.SkipZigTest;
    const io = std.testing.io;
    var controller = ShutdownController.init(io);
    var fixture: DrainFixture = .{ .controller = &controller, .budget_ms = 100, .request_timeout_ms = 5000, .connection_threads = 1, .release = .init(true) };
    const thread = try std.Thread.spawn(.{}, DrainFixture.serveFixture, .{&fixture});
    defer {
        controller.request();
        thread.join();
    }
    var silent: [8]std.Io.net.Stream = undefined;
    var opened: usize = 0;
    defer for (silent[0..opened]) |peer| peer.close(io);
    for (&silent) |*peer| {
        peer.* = try fixture.connect();
        opened += 1;
    }
    const started = std.Io.Clock.now(.awake, io).nanoseconds;
    const peer = try fixture.connect();
    defer peer.close(io);
    var buffer: [2048]u8 = undefined;
    var reader = peer.reader(io, &buffer);
    try sendRequests(peer, 1);
    try expectResponses(&reader.interface, 1);
    // Far below the deadline a silent peer would have held the only thread for.
    try std.testing.expect(std.Io.Clock.now(.awake, io).nanoseconds - started < 2 * std.time.ns_per_s);
}

test "a parked keep-alive connection serves later and pipelined requests" {
    const io = std.testing.io;
    var controller = ShutdownController.init(io);
    var fixture: DrainFixture = .{ .controller = &controller, .budget_ms = 100, .request_timeout_ms = 2000, .connection_threads = 1, .release = .init(true) };
    const thread = try std.Thread.spawn(.{}, DrainFixture.serveFixture, .{&fixture});
    defer {
        controller.request();
        thread.join();
    }
    const peer = try fixture.connect();
    defer peer.close(io);
    var buffer: [4096]u8 = undefined;
    var reader = peer.reader(io, &buffer);
    for (0..3) |_| {
        try std.Io.sleep(io, .fromMilliseconds(30), .awake);
        try sendRequests(peer, 1);
        try expectResponses(&reader.interface, 1);
    }
    // The second request is already buffered when the first response ends.
    try sendRequests(peer, 2);
    try expectResponses(&reader.interface, 2);
}

test "a parked connection that stays silent is closed at the request deadline" {
    const io = std.testing.io;
    var controller = ShutdownController.init(io);
    var fixture: DrainFixture = .{ .controller = &controller, .budget_ms = 100, .request_timeout_ms = 100, .release = .init(true) };
    const thread = try std.Thread.spawn(.{}, DrainFixture.serveFixture, .{&fixture});
    defer {
        controller.request();
        thread.join();
    }
    const peer = try fixture.connect();
    defer peer.close(io);
    var buffer: [128]u8 = undefined;
    var reader = peer.reader(io, &buffer);
    try std.testing.expectError(error.EndOfStream, reader.interface.takeByte());
}

var released_files: usize = 0;

fn countFileRelease(body: http.response.FileBody) void {
    released_files += 1;
    body.handle.close(body.io);
}

fn fileDispatch(
    context: *anyopaque,
    _: std.mem.Allocator,
    _: http.Request,
    _: *const cancellation.Token,
    _: *const deadline.Deadline,
    io: ?std.Io,
) http.Response {
    const dir: *std.testing.TmpDir = @ptrCast(@alignCast(context));
    const file = dir.dir.openFile(io.?, "body", .{}) catch return http.Response.text("missing");
    return http.Response.file("text/plain", .{ .io = io.?, .handle = file, .length = 5, .release = countFileRelease });
}

test "a file opened per request is released after serialization" {
    const io = std.testing.io;
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    try dir.dir.writeFile(io, .{ .sub_path = "body", .data = "hello" });
    released_files = 0;
    const dispatcher: Dispatcher = .{ .context = @ptrCast(&dir), .dispatch = fileDispatch };
    for ([_][]const u8{ "GET", "HEAD" }, 1..) |method, expected| {
        var request_buffer: [64]u8 = undefined;
        var reader = std.Io.Reader.fixed(try std.fmt.bufPrint(&request_buffer, "{s} / HTTP/1.1\r\nHost: localhost\r\n\r\n", .{method}));
        var output = std.Io.Writer.Allocating.init(std.testing.allocator);
        defer output.deinit();
        try handleOneWithIo(io, dispatcher, std.testing.allocator, &reader, &output.writer, .{});
        try std.testing.expectEqual(expected, released_files);
    }
}

fn expectExchange(input: []const u8, dispatch: DispatchFn, expected: []const []const u8, forbidden: []const []const u8) !void {
    var context: u8 = 0;
    var reader = std.Io.Reader.fixed(input);
    var output = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer output.deinit();
    // A rejected head or an exhausted input ends the connection with an error.
    handleConnectionWithIo(null, .{ .context = @ptrCast(&context), .dispatch = dispatch }, std.testing.allocator, &reader, &output.writer, .{ .max_body_bytes = 32 }) catch {};
    for (expected) |text| try std.testing.expect(std.mem.find(u8, output.written(), text) != null);
    for (forbidden) |text| try std.testing.expect(std.mem.find(u8, output.written(), text) == null);
}

fn echoDispatch(_: *anyopaque, _: std.mem.Allocator, request: http.Request, _: *const cancellation.Token, _: *const deadline.Deadline, _: ?std.Io) http.Response {
    return http.Response.text(request.body);
}

fn emptyDispatch(_: *anyopaque, _: std.mem.Allocator, _: http.Request, _: *const cancellation.Token, _: *const deadline.Deadline, _: ?std.Io) http.Response {
    return .{ .status = .no_content };
}

test "HEAD carrying framing headers cannot reach the body reader" {
    try expectExchange("HEAD / HTTP/1.1\r\nHost: x\r\nContent-Length: 0\r\n\r\n", testDispatch, &.{"200 OK"}, &.{});
    try expectExchange("HEAD / HTTP/1.1\r\nHost: x\r\nTransfer-Encoding: chunked\r\n\r\n", testDispatch, &.{"400 Bad Request"}, &.{"200 OK"});
}

test "hostile chunk framing is answered, not executed" {
    const head = "POST / HTTP/1.1\r\nHost: x\r\nTransfer-Encoding: chunked\r\n\r\n";
    try expectExchange(head ++ "ffffffffffffffff\r\nAAAA", echoDispatch, &.{"413"}, &.{"200 OK"});
    try expectExchange(head ++ "g\r\n0123456789abcdef\r\n0\r\n\r\n", echoDispatch, &.{"400 Bad Request"}, &.{"200 OK"});
    try expectExchange(head ++ "5\r\nhello\r\n0\r\n\r\nGET / HTTP/1.1\r\nHost: x\r\n\r\n", echoDispatch, &.{ "200 OK", "hello" }, &.{"400"});
}

test "lenient framing headers are rejected" {
    for ([_][]const u8{
        "Content-Length: +5\r\n",
        "Content-Length: 1_0\r\n",
        "Transfer-Encoding: none\r\nContent-Length: 5\r\n",
        "Transfer-Encoding: chunked\r\nTransfer-Encoding: chunked\r\n",
    }) |headers| {
        var buffer: [256]u8 = undefined;
        const input = try std.fmt.bufPrint(&buffer, "POST / HTTP/1.1\r\nHost: x\r\n{s}\r\nhello", .{headers});
        try expectExchange(input, echoDispatch, &.{}, &.{"200 OK"});
    }
    try expectExchange("POST / HTTP/1.0\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n", echoDispatch, &.{"400 Bad Request"}, &.{"200 OK"});
}

test "a 204 keeps the connection and a close token ends it" {
    const get = "GET / HTTP/1.1\r\nHost: x\r\n\r\n";
    try expectExchange(get ++ get, emptyDispatch, &.{"204 No Content\r\n"}, &.{ "connection: close", "content-length" });
    var context: u8 = 0;
    var reader = std.Io.Reader.fixed("GET / HTTP/1.1\r\nHost: x\r\nConnection: close, foo\r\n\r\n" ++ get);
    var output = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer output.deinit();
    try handleConnectionWithIo(null, .{ .context = @ptrCast(&context), .dispatch = testDispatch }, std.testing.allocator, &reader, &output.writer, .{});
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, output.written(), "200 OK"));
}

test "an idle connection does not hold shutdown for its read timeout" {
    const io = std.testing.io;
    var controller = ShutdownController.init(io);
    var fixture: DrainFixture = .{ .controller = &controller, .budget_ms = 20_000, .request_timeout_ms = 20_000 };
    const thread = try std.Thread.spawn(.{}, DrainFixture.serveFixture, .{&fixture});
    defer {
        fixture.release.store(true, .release);
        controller.request();
        thread.join();
    }
    const peer = try fixture.connect();
    defer peer.close(io);
    try std.Io.sleep(io, .fromMilliseconds(50), .awake);
    controller.request();
    try fixture.done.waitTimeout(io, connection.timeoutFromMilliseconds(5000));
    try std.testing.expect(fixture.result == null);
}
