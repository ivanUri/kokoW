//! Initial HTTP/1 transport adapter. One request per connection, bounded
//! headers/body, sequential serving. The dispatch engine does not depend on it.
const std = @import("std");
const http = @import("http.zig");
const App = @import("app.zig").App;
const core_config = @import("core/config.zig");
const transport = @import("runtime/transport.zig");
const concurrent = @import("runtime/concurrent.zig");
const http1 = @import("runtime/http1.zig");
const socket = @import("runtime/socket.zig");

pub const header_buffer_bytes = 16 * 1024;
pub const max_headers = 64;
pub const max_response_headers = 32;

pub const Options = struct {
    max_body_bytes: usize = 1024 * 1024,
    max_headers: usize = max_headers,
    max_response_headers: usize = max_response_headers,
    request_timeout_ms: ?u64 = null,
    write_timeout_ms: ?u64 = null,
    max_workers: usize = 4,
    queue_capacity: usize = 64,
    keep_alive: bool = true,
    max_requests_per_connection: ?usize = 100,
    /// A bounded accept count is useful for embedders and smoke tests. It is
    /// a total accept budget for this sequential adapter, not active capacity.
    max_connections: ?usize = null,

    pub fn fromConfig(config: core_config.Config) Options {
        return .{
            .max_body_bytes = config.max_body_bytes,
            .max_headers = config.max_headers,
            .max_response_headers = config.max_response_headers,
            .request_timeout_ms = config.read_timeout_ms,
            .write_timeout_ms = config.write_timeout_ms,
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
    }
};

fn reservedHeader(name: []const u8) bool {
    for ([_][]const u8{ "content-length", "transfer-encoding", "connection", "content-type", "trailer", "upgrade" }) |reserved| {
        if (std.ascii.eqlIgnoreCase(name, reserved)) return true;
    }
    return false;
}

fn writeResponse(req: *std.http.Server.Request, response: http.Response, options: Options, keep_alive: bool) !void {
    var headers: [max_response_headers + 1]http.Header = undefined;
    const code = @backingInt(response.status);
    if (response.headers.len > options.max_response_headers or !http.isHeaderValue(response.content_type) or
        code < 200 or code > 599) return writeError(req, .internal_server_error, "Internal server error");
    headers[0] = .{ .name = "content-type", .value = response.content_type };
    for (response.headers, 0..) |header, i| {
        if (!http.isToken(header.name) or !http.isHeaderValue(header.value) or reservedHeader(header.name))
            return writeError(req, .internal_server_error, "Internal server error");
        headers[i + 1] = header;
    }
    const no_body = code == 204 or code == 205 or code == 304;
    if (response.stream != null and (no_body or response.body.len != 0))
        return writeError(req, .internal_server_error, "Internal server error");
    if (response.stream) |stream| {
        var stream_buffer: [4096]u8 = undefined;
        var body = try req.respondStreaming(&stream_buffer, .{
            .respond_options = .{
                .status = response.status,
                .version = req.head.version,
                .keep_alive = keep_alive,
                .extra_headers = headers[0 .. response.headers.len + 1],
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
        .extra_headers = headers[0 .. response.headers.len + 1],
        // 204/304 must not emit a fabricated Content-Length.
        .transfer_encoding = if (code == 204 or code == 304) .none else null,
    });
}

fn writeError(req: *std.http.Server.Request, status: http.Status, message: []const u8) !void {
    // Reject the request without acknowledging Expect or consuming a body.
    req.head.expect = null;
    try req.respond(message, .{
        .status = status,
        .version = req.head.version,
        .keep_alive = false,
        .extra_headers = &.{.{ .name = "content-type", .value = "text/plain; charset=utf-8" }},
    });
}

fn writeErrorAndClose(req: *std.http.Server.Request, status: http.Status, message: []const u8) !bool {
    try writeError(req, status, message);
    return false;
}

/// Handles a single HTTP/1 message. Also supports in-memory wire-level tests.
/// No reuse of the connection is permitted, including after an error.
pub fn handleOne(app: App, allocator: std.mem.Allocator, input: *std.Io.Reader, output: *std.Io.Writer, options: Options) !void {
    return handleOneWithIo(null, app, allocator, input, output, options);
}

/// Handles one request while carrying the actual runtime I/O into the request
/// scope. The nullable I/O keeps the in-memory adapter and its wire tests
/// transport-independent.
pub fn handleOneWithIo(
    io: ?std.Io,
    app: App,
    allocator: std.mem.Allocator,
    input: *std.Io.Reader,
    output: *std.Io.Writer,
    options: Options,
) !void {
    try options.validate();
    var http_server = std.http.Server.init(input, output);
    var loop = try http1.RequestLoop.init(1);
    _ = try handleRequest(io, app, allocator, &http_server, options, true, &loop);
}

/// Handles a bounded sequence of requests on one connection. This is useful
/// for embedders that already own the connection and for deterministic wire
/// tests; the network listener uses the same loop inside worker tasks.
pub fn handleConnectionWithIo(
    io: ?std.Io,
    app: App,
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
        const keep_alive = try handleRequest(io, app, allocator, &http_server, options, force_close, &loop);
        if (!keep_alive) break;
    }
}

fn handleRequest(
    io: ?std.Io,
    app: App,
    allocator: std.mem.Allocator,
    http_server: *std.http.Server,
    options: Options,
    force_close: bool,
    loop: *http1.RequestLoop,
) !bool {
    try options.validate();
    var scope = transport.RequestScope.init(allocator, io, options.request_timeout_ms, options.write_timeout_ms);
    defer scope.close();
    try scope.begin();
    var req = try http_server.receiveHead();
    try loop.accept();

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    if (req.head.method == .CONNECT or req.head.method == .TRACE)
        return writeErrorAndClose(&req, .not_implemented, "Unsupported method");
    const declared = req.head.content_length orelse 0;
    if (declared > options.max_body_bytes) return writeErrorAndClose(&req, .payload_too_large, "Request body too large");
    if (req.head.transfer_encoding != .none and req.head.transfer_encoding != .chunked) {
        if (req.head.content_length != null) return writeErrorAndClose(&req, .bad_request, "Ambiguous framing");
        return writeErrorAndClose(&req, .not_implemented, "Transfer encoding unsupported");
    }
    if (req.head.transfer_encoding == .chunked and req.head.content_length != null)
        return writeErrorAndClose(&req, .bad_request, "Ambiguous framing");
    if (req.head.transfer_compression != .identity) return writeErrorAndClose(&req, .unsupported_media_type, "Content encoding unsupported");
    if (req.head.expect) |expect| {
        if ((declared == 0 and req.head.transfer_encoding == .none) or !std.ascii.eqlIgnoreCase(expect, "100-continue"))
            return writeErrorAndClose(&req, .expectation_failed, "Unsupported expectation");
        // Normalize the accepted token for std.http's exact comparison.
        req.head.expect = "100-continue";
    }
    if (declared > 0 and !req.head.method.requestHasBody())
        return writeErrorAndClose(&req, .bad_request, "Body unsupported for method");

    // Copy every borrowed header and target before readerExpectContinue
    // invalidates the head buffer. Never pass pointers into the transport
    // buffer to application handlers after starting a body read.
    const target = try a.dupe(u8, req.head.target);
    var headers: std.ArrayList(http.Header) = .empty;
    var host_count: usize = 0;
    var cursor = req.iterateHeaders();
    while (cursor.next()) |header| {
        if (headers.items.len == options.max_headers) return writeErrorAndClose(&req, .request_header_fields_too_large, "Too many headers");
        if (!http.isToken(header.name) or !http.isHeaderValue(header.value))
            return writeErrorAndClose(&req, .bad_request, "Invalid header");
        if (std.ascii.eqlIgnoreCase(header.name, "host")) {
            host_count += 1;
            if (host_count > 1 or header.value.len == 0) return writeErrorAndClose(&req, .bad_request, "Invalid host");
        }
        if (std.ascii.eqlIgnoreCase(header.name, "upgrade")) return writeErrorAndClose(&req, .not_implemented, "Upgrade unsupported");
        try headers.append(a, .{
            .name = try a.dupe(u8, header.name),
            .value = try a.dupe(u8, header.value),
        });
    }
    if (req.head.version == .@"HTTP/1.1" and host_count != 1)
        return writeErrorAndClose(&req, .bad_request, "Host required");

    var request = http.Request.init(req.head.method, target, headers.items, "") catch
        return writeErrorAndClose(&req, .bad_request, "Invalid request target");

    if (declared > 0) {
        const body = try a.alloc(u8, @intCast(declared));
        var buffer: [4096]u8 = undefined;
        const reader = try req.readerExpectContinue(&buffer);
        reader.readSliceAll(body) catch return writeErrorAndClose(&req, .bad_request, "Incomplete request body");
        request.body = body;
    } else if (req.head.transfer_encoding == .chunked) {
        const body = try a.alloc(u8, options.max_body_bytes + 1);
        var buffer: [4096]u8 = undefined;
        const reader = try req.readerExpectContinue(&buffer);
        var total: usize = 0;
        while (total < body.len) {
            const n = reader.readSliceShort(body[total..]) catch return writeErrorAndClose(&req, .bad_request, "Incomplete request body");
            total += n;
            if (n == 0) break;
        }
        if (total > options.max_body_bytes)
            return writeErrorAndClose(&req, .payload_too_large, "Request body too large");
        request.body = body[0..total];
    }
    try scope.dispatch();
    const response = app.handleWithRuntime(a, request, &scope.cancellation, &scope.deadline, io);
    try scope.write();
    const response_plan = try loop.planResponse(.{
        .version = if (req.head.version == .@"HTTP/1.1") .http_1_1 else .http_1_0,
        .connection_close = !req.head.keep_alive,
        .connection_keep_alive = req.head.keep_alive,
    }, .{
        .status = @backingInt(response.status),
        .body_length = if (response.stream == null) response.body.len else null,
        .streaming = response.stream != null,
        .force_close = force_close or !options.keep_alive,
    });
    try writeResponse(&req, response, options, response_plan.keep_alive);
    try loop.finish(response_plan);
    return response_plan.keep_alive;
}

const ConnectionTask = struct {
    io: std.Io,
    allocator: std.mem.Allocator,
    stream: std.Io.net.Stream,
    app: App,
    options: Options,
};

fn runConnection(raw: *anyopaque) void {
    const task: *ConnectionTask = @ptrCast(@alignCast(raw));
    var owned = socket.Socket.init(task.io, task.stream, .{
        .read_timeout = timeoutFromMilliseconds(task.io, task.options.request_timeout_ms),
        .write_timeout = timeoutFromMilliseconds(task.io, task.options.write_timeout_ms),
    });
    defer owned.close();

    var read_buffer: [header_buffer_bytes]u8 = undefined;
    var write_buffer: [4096]u8 = undefined;
    var reader = owned.reader(&read_buffer);
    var writer = owned.writer(&write_buffer);
    handleConnectionWithIo(task.io, task.app, task.allocator, &reader.interface, &writer.interface, task.options) catch |err| {
        std.log.debug("HTTP connection ended: {s}", .{@errorName(err)});
    };
}

fn destroyConnection(raw: *anyopaque) void {
    const task: *ConnectionTask = @ptrCast(@alignCast(raw));
    task.allocator.destroy(task);
}

fn timeoutFromMilliseconds(io: std.Io, timeout_ms: ?u64) std.Io.Timeout {
    _ = io;
    const milliseconds = timeout_ms orelse return .none;
    return .{ .duration = .{
        .raw = .{ .nanoseconds = @intCast(milliseconds * std.time.ns_per_ms) },
        .clock = .awake,
    } };
}

/// Concurrent loopback-ready server. Accepted streams transfer to a bounded
/// worker pool; queue saturation closes the new stream instead of allocating
/// unbounded work. Each worker can reuse a connection only when framing is
/// self-delimiting and the request permits keep-alive.
pub fn serve(io: std.Io, allocator: std.mem.Allocator, address: std.Io.net.IpAddress, app: App, options: Options) !void {
    try options.validate();
    var listener = try address.listen(io, .{ .reuse_address = true });
    defer listener.deinit(io);
    var pool = try concurrent.Pool.init(io, allocator, .{
        .worker_count = options.max_workers,
        .queue_capacity = options.queue_capacity,
    });
    defer pool.deinit();
    try pool.start();
    defer {
        pool.shutdown(.drain);
        pool.join() catch {};
    }

    var accepted: usize = 0;
    while (options.max_connections == null or accepted < options.max_connections.?) {
        const connection = try listener.accept(io);
        accepted += 1;
        const task = allocator.create(ConnectionTask) catch {
            connection.close(io);
            continue;
        };
        task.* = .{ .io = io, .allocator = allocator, .stream = connection, .app = app, .options = options };
        pool.trySubmit(.{
            .context = @ptrCast(task),
            .run = runConnection,
            .destroy = destroyConnection,
        }) catch {
            connection.close(io);
            allocator.destroy(task);
        };
    }
}

fn echo(ctx: *@import("app.zig").Context) !http.Response {
    return .{
        .body = ctx.request.body,
        .headers = &.{.{ .name = "x-echo", .value = "yes" }},
    };
}
fn hello(_: *@import("app.zig").Context) !http.Response {
    return http.Response.text("hello");
}
fn invalid(_: *@import("app.zig").Context) !http.Response {
    return .{ .body = "unsafe", .headers = &.{.{ .name = "x-invalid", .value = "injected\r\nX-Bad: yes" }} };
}

const StreamFixture = struct {
    parts: []const []const u8,
};

var stream_fixture = StreamFixture{ .parts = &.{ "hello", " ", "stream" } };

fn streamBody(raw: *anyopaque, writer: *std.Io.Writer) !void {
    const fixture: *StreamFixture = @ptrCast(@alignCast(raw));
    for (fixture.parts) |part| {
        try writer.writeAll(part);
        try writer.flush();
    }
}

fn streaming(_: *@import("app.zig").Context) !http.Response {
    return http.Response.streaming("text/plain", .{ .context = @ptrCast(&stream_fixture), .write = streamBody });
}

fn testWire(raw: []const u8, options: Options, expected: []const []const u8, absent: ?[]const u8) !void {
    const app = try App.init(&.{
        .{ .method = .GET, .pattern = "/", .handler = hello },
        .{ .method = .POST, .pattern = "/echo", .handler = echo },
        .{ .method = .GET, .pattern = "/invalid", .handler = invalid },
    }, &.{});
    var reader = std.Io.Reader.fixed(raw);
    var writer = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer writer.deinit();
    try handleOne(app, std.testing.allocator, &reader, &writer.writer, options);
    const wire = writer.written();
    for (expected) |part| {
        if (std.mem.find(u8, wire, part) == null) {
            std.debug.print("Expected {s} in HTTP response:\n{s}\n", .{ part, wire });
            return error.TestUnexpectedResult;
        }
    }
    if (absent) |part| try std.testing.expect(std.mem.find(u8, wire, part) == null);
}

test "HTTP wire GET HEAD and 404" {
    try testWire("GET / HTTP/1.1\r\nHost: localhost\r\n\r\n", .{}, &.{ "200 OK", "connection: close", "content-length: 5", "\r\n\r\nhello" }, null);
    try testWire("HEAD / HTTP/1.1\r\nHost: localhost\r\n\r\n", .{}, &.{ "200 OK", "content-length: 5" }, "\r\n\r\nhello");
    try testWire("GET /missing HTTP/1.1\r\nHost: localhost\r\n\r\n", .{}, &.{"404 Not Found"}, null);
}
test "HTTP wire accepts bounded body and rejects oversized or truncated body" {
    try testWire("POST /echo HTTP/1.1\r\nHost: localhost\r\nContent-Length: 3\r\n\r\nABC", .{}, &.{ "200 OK", "x-echo: yes", "\r\n\r\nABC" }, null);
    try testWire("POST /echo HTTP/1.1\r\nHost: localhost\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nABC\r\n0\r\n\r\n", .{}, &.{ "200 OK", "x-echo: yes", "\r\n\r\nABC" }, null);
    try testWire("POST /echo HTTP/1.1\r\nHost: localhost\r\nContent-Length: 3\r\n\r\nABC", .{ .max_body_bytes = 2 }, &.{"413"}, "ABC");
    try testWire("POST /echo HTTP/1.1\r\nHost: localhost\r\nContent-Length: 5\r\n\r\nABC", .{}, &.{"400"}, "ABC");
}
test "HTTP wire rejects ambiguity, invalid host and unsafe response headers" {
    try testWire("POST /echo HTTP/1.1\r\nHost: localhost\r\nContent-Length: 3\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n", .{}, &.{"400"}, null);
    try testWire("GET / HTTP/1.1\r\n\r\n", .{}, &.{"400"}, null);
    try testWire("GET / HTTP/1.1\r\nHost: a\r\nHost: b\r\n\r\n", .{}, &.{"400"}, null);
    try testWire("GET /invalid HTTP/1.1\r\nHost: localhost\r\n\r\n", .{}, &.{"500"}, "X-Bad");
}

test "transport options map config limits and reject invalid values" {
    const options = Options.fromConfig(.{
        .max_body_bytes = 128,
        .max_headers = 4,
        .max_response_headers = 3,
        .max_connections = 2,
        .max_workers = 2,
        .queue_capacity = 8,
        .read_timeout_ms = 10,
        .write_timeout_ms = 20,
    });
    try options.validate();
    try std.testing.expectEqual(@as(usize, 128), options.max_body_bytes);
    try std.testing.expectEqual(@as(?u64, 10), options.request_timeout_ms);
    try std.testing.expectEqual(@as(?u64, 20), options.write_timeout_ms);
    try std.testing.expectEqual(@as(usize, 2), options.max_workers);
    try std.testing.expectEqual(@as(usize, 8), options.queue_capacity);
    try std.testing.expectError(error.InvalidHeaderLimit, (Options{ .max_headers = max_headers + 1 }).validate());
    try std.testing.expectError(error.InvalidConnectionLimit, (Options{ .max_connections = 0 }).validate());
}

test "HTTP/1 keep-alive reuses a connection only through a bounded loop" {
    const app = try App.init(&.{.{ .method = .GET, .pattern = "/", .handler = hello }}, &.{});
    const raw = "GET / HTTP/1.1\r\nHost: localhost\r\n\r\n" ++
        "GET / HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n";
    var reader = std.Io.Reader.fixed(raw);
    var writer = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer writer.deinit();
    try handleConnectionWithIo(null, app, std.testing.allocator, &reader, &writer.writer, .{ .max_requests_per_connection = 2 });
    const wire = writer.written();
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, wire, "200 OK"));
    try std.testing.expect(std.mem.find(u8, wire, "connection: close") != null);
}

test "HTTP streaming response uses bounded chunked writes" {
    const app = try App.init(&.{.{ .method = .GET, .pattern = "/", .handler = streaming }}, &.{});
    var reader = std.Io.Reader.fixed("GET / HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n");
    var writer = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer writer.deinit();
    try handleConnectionWithIo(null, app, std.testing.allocator, &reader, &writer.writer, .{ .max_requests_per_connection = 1 });
    const wire = writer.written();
    try std.testing.expect(std.mem.find(u8, wire, "transfer-encoding: chunked") != null);
    try std.testing.expect(std.mem.find(u8, wire, "00000005\r\nhello\r\n00000001\r\n \r\n00000006\r\nstream\r\n0\r\n\r\n") != null);
}
