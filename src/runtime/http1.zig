//! HTTP/1 connection policy, response streaming, and bounded backpressure.
//!
//! This module is deliberately independent of KokoW's request dispatcher. It
//! does not parse HTTP headers or own a socket. An adapter supplies the
//! validated request facts, chooses a ResponsePlan, and drives ResponseStream
//! with its std.Io.Reader/Writer. A writer error is terminal for the current
//! connection; adapters must close the connection rather than retry bytes that
//! may already have reached the peer.
const std = @import("std");

pub const Error = error{
    InvalidPolicy,
    InvalidFraming,
    InvalidState,
    RequestLimitReached,
    ConnectionClosed,
    BufferTooSmall,
    Backpressure,
    Closed,
    StreamFinished,
    UnexpectedEndOfStream,
};

pub const Version = enum {
    http_1_0,
    http_1_1,
};

pub const Framing = enum {
    none,
    content_length,
    chunked,
    close_delimited,

    pub fn isSelfDelimited(self: Framing) bool {
        return self != .close_delimited;
    }
};

pub const RequestInfo = struct {
    version: Version,
    connection_close: bool = false,
    connection_keep_alive: bool = false,
};

pub const ResponseInfo = struct {
    status: u16,
    /// Null means the body length is not known before streaming starts.
    body_length: ?u64 = null,
    streaming: bool = false,
    connection_close: bool = false,
    force_close: bool = false,
};

pub const ResponsePlan = struct {
    framing: Framing,
    content_length: ?u64 = null,
    keep_alive: bool,

    pub fn validate(self: ResponsePlan) !void {
        switch (self.framing) {
            .none => {
                if (self.content_length != null) return error.InvalidFraming;
            },
            .content_length => {
                if (self.content_length == null) return error.InvalidFraming;
            },
            .chunked, .close_delimited => {
                if (self.content_length != null) return error.InvalidFraming;
            },
        }
        if (self.framing == .close_delimited and self.keep_alive) return error.InvalidFraming;
    }

    pub fn requiresConnectionClose(self: ResponsePlan) bool {
        return self.framing == .close_delimited or !self.keep_alive;
    }
};

/// One request/response exchange is admitted at a time. The adapter calls
/// accept before parsing/dispatch, planResponse after it has a response
/// description, and finish only after the response bytes and framing trailer
/// have been fully written.
pub const RequestLoop = struct {
    max_requests: ?usize = null,
    served: usize = 0,
    in_flight: bool = false,
    closed: bool = false,

    pub fn init(max_requests: ?usize) !RequestLoop {
        if (max_requests) |limit| if (limit == 0) return error.InvalidPolicy;
        return .{ .max_requests = max_requests };
    }

    pub fn accept(self: *RequestLoop) !void {
        if (self.closed) return error.ConnectionClosed;
        if (self.in_flight) return error.InvalidState;
        if (self.max_requests) |limit| if (self.served >= limit) return error.RequestLimitReached;
        self.in_flight = true;
    }

    pub fn planResponse(
        self: *const RequestLoop,
        request: RequestInfo,
        response: ResponseInfo,
    ) !ResponsePlan {
        if (self.closed or !self.in_flight) return error.InvalidState;
        if (response.streaming and response.body_length != null) return error.InvalidFraming;

        const no_body = response.status >= 100 and response.status < 200 or
            response.status == 204 or response.status == 205 or response.status == 304;
        if (no_body) {
            if (response.streaming) return error.InvalidFraming;
            if (response.body_length) |length| if (length != 0) return error.InvalidFraming;
        }

        const framing: Framing = if (no_body) .none else if (response.body_length != null) .content_length else switch (request.version) {
            .http_1_1 => if (response.streaming) .chunked else .close_delimited,
            .http_1_0 => .close_delimited,
        };

        const next_request_allowed = self.max_requests == null or self.served + 1 < self.max_requests.?;
        const version_allows_reuse = request.version == .http_1_1 or request.connection_keep_alive;
        const keep_alive = framing.isSelfDelimited() and next_request_allowed and version_allows_reuse and
            !request.connection_close and !response.connection_close and !response.force_close;

        return .{
            .framing = framing,
            .content_length = if (framing == .content_length) response.body_length else null,
            .keep_alive = keep_alive,
        };
    }

    pub fn finish(self: *RequestLoop, plan: ResponsePlan) !void {
        if (self.closed or !self.in_flight) return error.InvalidState;
        try plan.validate();
        self.served += 1;
        self.in_flight = false;
        if (!plan.keep_alive) self.closed = true;
    }
};

pub const Frame = struct {
    parts: [3][]const u8 = .{ "", "", "" },
    part_count: usize = 0,
    body_bytes: usize = 0,
    final: bool = false,

    /// Writes one already-prepared frame. If this returns a writer error the
    /// connection must be abandoned; ResponseStream intentionally keeps its
    /// state pending so callers can inspect it, but cannot make a partial wire
    /// frame safe to replay after an arbitrary writer failure.
    pub fn write(self: *const Frame, writer: *std.Io.Writer) !void {
        var parts = self.parts;
        try writer.writeVecAll(parts[0..self.part_count]);
    }
};

/// Pull-based response body streamer. The body_buffer is caller-owned and must
/// remain valid until the stream is finished. prepare borrows it; the caller
/// writes the returned Frame and then calls commit. This makes bounded output
/// backpressure explicit: a caller can retain a prepared frame until its sink
/// accepts it without reading the source again.
pub const ResponseStream = struct {
    reader: *std.Io.Reader,
    plan: ResponsePlan,
    body_buffer: []u8,
    header_buffer: [32]u8 = undefined,
    remaining: ?u64,
    prepared: ?Frame = null,
    finished: bool = false,

    pub fn init(reader: *std.Io.Reader, plan: ResponsePlan, body_buffer: []u8) !ResponseStream {
        try plan.validate();
        if (plan.framing != .none and body_buffer.len == 0) return error.BufferTooSmall;
        if (plan.framing == .content_length and plan.content_length == null) return error.InvalidFraming;
        if (plan.framing != .content_length and plan.content_length != null) return error.InvalidFraming;
        return .{
            .reader = reader,
            .plan = plan,
            .body_buffer = body_buffer,
            .remaining = plan.content_length,
        };
    }

    pub fn prepare(self: *ResponseStream) !Frame {
        if (self.prepared) |frame| return frame;
        if (self.finished) return error.StreamFinished;

        var frame: Frame = .{};
        switch (self.plan.framing) {
            .none => {
                frame.final = true;
            },
            .content_length => {
                const remaining = self.remaining orelse return error.InvalidFraming;
                const want: usize = @intCast(@min(remaining, @as(u64, self.body_buffer.len)));
                const n = try self.reader.readSliceShort(self.body_buffer[0..want]);
                if (n != want) return error.UnexpectedEndOfStream;
                frame.parts[0] = self.body_buffer[0..n];
                frame.part_count = 1;
                frame.body_bytes = n;
                frame.final = n == remaining;
            },
            .chunked => {
                const n = try self.reader.readSliceShort(self.body_buffer);
                if (n == 0) {
                    frame.parts[0] = "0\r\n\r\n";
                    frame.part_count = 1;
                    frame.final = true;
                } else {
                    const header = std.fmt.bufPrint(&self.header_buffer, "{x}\r\n", .{n}) catch unreachable;
                    frame.parts[0] = header;
                    frame.parts[1] = self.body_buffer[0..n];
                    frame.parts[2] = "\r\n";
                    frame.part_count = 3;
                    frame.body_bytes = n;
                }
            },
            .close_delimited => {
                const n = try self.reader.readSliceShort(self.body_buffer);
                frame.parts[0] = self.body_buffer[0..n];
                frame.part_count = if (n == 0) 0 else 1;
                frame.body_bytes = n;
                frame.final = n == 0;
            },
        }
        self.prepared = frame;
        return frame;
    }

    pub fn commit(self: *ResponseStream) !void {
        const frame = self.prepared orelse return error.InvalidState;
        if (self.plan.framing == .content_length) {
            const remaining = self.remaining orelse return error.InvalidFraming;
            if (frame.body_bytes > remaining) return error.InvalidFraming;
            self.remaining = remaining - frame.body_bytes;
        }
        self.prepared = null;
        if (frame.final or self.plan.framing == .none) self.finished = true;
    }

    pub fn writeNext(self: *ResponseStream, writer: *std.Io.Writer) !Frame {
        const frame = try self.prepare();
        try frame.write(writer);
        try self.commit();
        return frame;
    }
};

/// Fixed-capacity, mutex-protected byte queue. The push operation is
/// all-or-nothing and returns Backpressure when the complete slice does not
/// fit. It never grows, allocates, or blocks waiting for a consumer. This is
/// suitable as an explicit producer/consumer boundary for a concurrent
/// adapter.
pub const BoundedBuffer = struct {
    storage: []u8,
    read_index: usize = 0,
    write_index: usize = 0,
    length: usize = 0,
    closed: bool = false,
    mutex: std.atomic.Mutex = .unlocked,

    pub fn init(storage: []u8) BoundedBuffer {
        return .{ .storage = storage };
    }

    pub fn capacity(self: *BoundedBuffer) usize {
        return self.storage.len;
    }

    pub fn readable(self: *BoundedBuffer) usize {
        self.lock();
        defer self.unlock();
        return self.length;
    }

    pub fn writable(self: *BoundedBuffer) usize {
        self.lock();
        defer self.unlock();
        return self.storage.len - self.length;
    }

    pub fn push(self: *BoundedBuffer, bytes: []const u8) !void {
        self.lock();
        defer self.unlock();
        if (self.closed) return error.Closed;
        if (bytes.len > self.storage.len - self.length) return error.Backpressure;
        self.copyIn(bytes);
    }

    pub fn pop(self: *BoundedBuffer, destination: []u8) usize {
        self.lock();
        defer self.unlock();
        const n = @min(destination.len, self.length);
        self.copyOut(destination[0..n]);
        return n;
    }

    pub fn close(self: *BoundedBuffer) void {
        self.lock();
        defer self.unlock();
        self.closed = true;
    }

    pub fn isClosed(self: *BoundedBuffer) bool {
        self.lock();
        defer self.unlock();
        return self.closed;
    }

    fn copyIn(self: *BoundedBuffer, bytes: []const u8) void {
        if (bytes.len == 0) return;
        const first = @min(bytes.len, self.storage.len - self.write_index);
        std.mem.copyForwards(u8, self.storage[self.write_index..][0..first], bytes[0..first]);
        if (first < bytes.len) std.mem.copyForwards(u8, self.storage[0 .. bytes.len - first], bytes[first..]);
        self.write_index = (self.write_index + bytes.len) % self.storage.len;
        self.length += bytes.len;
    }

    fn copyOut(self: *BoundedBuffer, destination: []u8) void {
        if (destination.len == 0) return;
        const first = @min(destination.len, self.storage.len - self.read_index);
        std.mem.copyForwards(u8, destination[0..first], self.storage[self.read_index..][0..first]);
        if (first < destination.len) std.mem.copyForwards(u8, destination[first..], self.storage[0 .. destination.len - first]);
        self.read_index = (self.read_index + destination.len) % self.storage.len;
        self.length -= destination.len;
    }

    fn lock(self: *BoundedBuffer) void {
        while (!self.mutex.tryLock()) std.atomic.spinLoopHint();
    }

    fn unlock(self: *BoundedBuffer) void {
        self.mutex.unlock();
    }
};

test "HTTP/1 request loop keeps only safely delimited responses alive" {
    var loop = try RequestLoop.init(2);
    const request: RequestInfo = .{ .version = .http_1_1 };

    try loop.accept();
    const fixed = try loop.planResponse(request, .{ .status = 200, .body_length = 3 });
    try std.testing.expectEqual(Framing.content_length, fixed.framing);
    try std.testing.expect(fixed.keep_alive);
    try loop.finish(fixed);

    try loop.accept();
    const streaming = try loop.planResponse(request, .{ .status = 200, .streaming = true });
    try std.testing.expectEqual(Framing.chunked, streaming.framing);
    try std.testing.expect(!streaming.keep_alive);
    try loop.finish(streaming);
    try std.testing.expectError(error.ConnectionClosed, loop.accept());
}

test "HTTP/1 response stream writes content length and chunked framing" {
    const calls = [_]std.testing.Reader.Call{.{ .buffer = "hello world" }};
    var input_buffer: [32]u8 = undefined;
    var input = std.testing.Reader.init(&input_buffer, &calls);
    var body_buffer: [4]u8 = undefined;
    var output_buffer: [128]u8 = undefined;
    var writer = std.Io.Writer.fixed(&output_buffer);

    var content = try ResponseStream.init(&input.interface, .{
        .framing = .content_length,
        .content_length = 11,
        .keep_alive = true,
    }, &body_buffer);
    while (!content.finished) _ = try content.writeNext(&writer);
    try std.testing.expectEqualStrings("hello world", writer.buffered());

    var chunk_input_buffer: [32]u8 = undefined;
    var chunk_input = std.testing.Reader.init(&chunk_input_buffer, &calls);
    var chunk_output_buffer: [128]u8 = undefined;
    var chunk_writer = std.Io.Writer.fixed(&chunk_output_buffer);
    var chunked = try ResponseStream.init(&chunk_input.interface, .{
        .framing = .chunked,
        .keep_alive = true,
    }, &body_buffer);
    while (!chunked.finished) _ = try chunked.writeNext(&chunk_writer);
    try std.testing.expectEqualStrings("4\r\nhell\r\n4\r\no wo\r\n3\r\nrld\r\n0\r\n\r\n", chunk_writer.buffered());
}

test "bounded buffer applies all-or-nothing backpressure and preserves FIFO" {
    var storage: [4]u8 = undefined;
    var queue = BoundedBuffer.init(&storage);
    try queue.push("ab");
    try queue.push("cd");
    try std.testing.expectError(error.Backpressure, queue.push("e"));

    var first: [3]u8 = undefined;
    try std.testing.expectEqual(@as(usize, 3), queue.pop(&first));
    try std.testing.expectEqualStrings("abc", &first);
    try queue.push("ef");

    var second: [3]u8 = undefined;
    try std.testing.expectEqual(@as(usize, 3), queue.pop(&second));
    try std.testing.expectEqualStrings("def", &second);
    queue.close();
    try std.testing.expectError(error.Closed, queue.push("x"));
}

test "HTTP/1 framing rejects ambiguous body declarations" {
    var loop = try RequestLoop.init(null);
    try loop.accept();
    try std.testing.expectError(error.InvalidFraming, loop.planResponse(.{ .version = .http_1_1 }, .{
        .status = 204,
        .body_length = 1,
    }));
    try std.testing.expectError(error.InvalidFraming, loop.planResponse(.{ .version = .http_1_1 }, .{
        .status = 200,
        .streaming = true,
        .body_length = 1,
    }));
}
