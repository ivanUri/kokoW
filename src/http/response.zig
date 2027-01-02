//! Engine-independent HTTP response values.
const std = @import("std");
const upgrade = @import("websocket.zig");
const headers = @import("headers.zig");
const cookies = @import("cookie.zig");

pub const Status = headers.Status;
pub const Header = headers.Header;

/// A streaming callback borrows the transport writer for one dispatch.
/// The callback owns its context and must not retain the writer after return.
pub const BodyStream = struct {
    context: *anyopaque,
    write: *const fn (*anyopaque, *std.Io.Writer) anyerror!void,
    /// Optional owner release hook. The runtime calls it exactly once after
    /// serialization, including HEAD and writer-failure paths.
    deinit: ?*const fn (*anyopaque) void = null,
};

/// Borrowed already-open regular file. Caller owns the handle until response
/// serialization ends. Positional reads do not mutate the shared seek position.
pub const FileBody = struct {
    io: std.Io,
    handle: std.Io.File,
    offset: u64 = 0,
    length: u64,
    /// Optional owner release hook. The runtime calls it exactly once after
    /// serialization, including HEAD and writer-failure paths. Use `close`
    /// for a file opened for this response; leave `null` for a borrowed one.
    release: ?*const fn (FileBody) void = null,

    pub fn close(self: FileBody) void {
        self.handle.close(self.io);
    }
};

/// Response body and header slices are borrowed until transport serialization
/// completes. JSON allocates a body owned by the caller, which must free it.
pub const Response = struct {
    status: Status = .ok,
    content_type: []const u8 = "text/plain; charset=utf-8",
    body: []const u8 = "",
    headers: []const Header = &.{},
    stream: ?BodyStream = null,
    file_body: ?FileBody = null,
    websocket_upgrade: ?upgrade.Upgrade = null,

    pub fn text(body: []const u8) Response {
        return .{ .body = body };
    }

    pub fn html(body: []const u8) Response {
        return .{ .body = body, .content_type = "text/html; charset=utf-8" };
    }

    /// The returned body is allocated with `allocator` and must be freed by
    /// the caller after response serialization has finished.
    pub fn json(allocator: std.mem.Allocator, value: anytype) !Response {
        return .{
            .content_type = "application/json",
            .body = try std.json.Stringify.valueAlloc(allocator, value, .{}),
        };
    }

    /// Adds a `Set-Cookie` header. Call with the request allocator, which owns
    /// the new header list until the response is sent.
    pub fn withCookie(self: Response, allocator: std.mem.Allocator, value: cookies.Cookie) !Response {
        const list = try allocator.alloc(Header, self.headers.len + 1);
        errdefer allocator.free(list);
        @memcpy(list[0..self.headers.len], self.headers);
        list[self.headers.len] = .{ .name = "set-cookie", .value = try value.serialize(allocator) };
        var result = self;
        result.headers = list;
        return result;
    }

    pub fn withStatus(self: Response, status: Status) Response {
        var result = self;
        result.status = status;
        return result;
    }

    /// Explicit opt-in from an authenticated application route. The runtime
    /// validates handshake and policy before writing any switching response.
    pub fn websocket(value: upgrade.Upgrade) Response {
        return .{ .status = .switching_protocols, .websocket_upgrade = value };
    }

    pub fn file(content_type: []const u8, value: FileBody) Response {
        return .{ .content_type = content_type, .file_body = value };
    }

    pub fn streaming(content_type: []const u8, stream: BodyStream) Response {
        return .{ .content_type = content_type, .stream = stream };
    }

    /// Releases a response-owned stream context or file. Response values are
    /// shallow moves: call this on the one value that still owns the resource,
    /// and clear ownership before handing it to the serializer.
    pub fn deinit(self: *Response) void {
        if (self.stream) |stream| {
            self.stream = null;
            if (stream.deinit) |release| release(stream.context);
        }
        if (self.file_body) |file_body| {
            self.file_body = null;
            if (file_body.release) |release| release(file_body);
        }
    }
};

test "response constructors preserve status and content type" {
    const text = Response.text("hello").withStatus(.created);
    try std.testing.expectEqual(Status.created, text.status);
    try std.testing.expectEqualStrings("hello", text.body);
    try std.testing.expectEqualStrings("text/plain; charset=utf-8", text.content_type);
    try std.testing.expectEqualStrings("text/html; charset=utf-8", Response.html("<p>x</p>").content_type);
}

test "JSON response body has explicit allocator ownership" {
    const allocator = std.testing.allocator;
    const response = try Response.json(allocator, .{ .value = @as(u32, 42) });
    defer allocator.free(response.body);
    try std.testing.expectEqualStrings("{\"value\":42}", response.body);
    try std.testing.expectEqualStrings("application/json", response.content_type);
}

test "response deinit releases a stream exactly once" {
    const State = struct { count: usize = 0 };
    var state = State{};
    const release = struct {
        fn call(context: *anyopaque) void {
            const value: *State = @ptrCast(@alignCast(context));
            value.count += 1;
        }
    }.call;
    var response = Response.streaming("text/plain", .{
        .context = @ptrCast(&state),
        .write = struct {
            fn call(_: *anyopaque, _: *std.Io.Writer) anyerror!void {}
        }.call,
        .deinit = release,
    });
    response.deinit();
    response.deinit();
    try std.testing.expectEqual(@as(usize, 1), state.count);
}
