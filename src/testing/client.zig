//! In-memory HTTP client for framework and application integration tests.
//!
//! TestClient exercises the real HTTP/1 request/response adapter without
//! opening a socket. The caller owns the immutable application/runtime and the
//! returned Response owns its raw wire bytes and parsed header table.
const std = @import("std");
const application = @import("../core/application.zig");
const http = @import("../http/root.zig");
const server = @import("../runtime/server.zig");

pub const Response = struct {
    allocator: std.mem.Allocator,
    raw: []u8,
    status: http.Status,
    headers: []http.Header,
    body: []const u8,

    pub fn deinit(self: *Response) void {
        self.allocator.free(self.headers);
        self.allocator.free(self.raw);
        self.* = undefined;
    }

    pub fn header(self: *const Response, name: []const u8) ?[]const u8 {
        for (self.headers) |item| if (std.ascii.eqlIgnoreCase(item.name, name)) return item.value;
        return null;
    }
};

pub const TestClient = struct {
    allocator: std.mem.Allocator,
    app: application.App,
    options: server.Options = .{},

    pub fn init(allocator: std.mem.Allocator, app: application.App) TestClient {
        return .{ .allocator = allocator, .app = app };
    }

    pub fn request(self: *const TestClient, method: http.Method, target: []const u8, headers: []const http.Header, body: []const u8) !Response {
        var request_bytes: std.ArrayList(u8) = .empty;
        defer request_bytes.deinit(self.allocator);
        try request_bytes.appendSlice(self.allocator, @tagName(method));
        try request_bytes.appendSlice(self.allocator, " ");
        try request_bytes.appendSlice(self.allocator, target);
        try request_bytes.appendSlice(self.allocator, " HTTP/1.1\r\n");

        var has_host = false;
        var has_content_length = false;
        for (headers) |header| {
            if (!http.isToken(header.name) or !http.isHeaderValue(header.value)) return error.InvalidHeader;
            if (std.ascii.eqlIgnoreCase(header.name, "host")) has_host = true;
            if (std.ascii.eqlIgnoreCase(header.name, "content-length")) has_content_length = true;
            try request_bytes.appendSlice(self.allocator, header.name);
            try request_bytes.appendSlice(self.allocator, ": ");
            try request_bytes.appendSlice(self.allocator, header.value);
            try request_bytes.appendSlice(self.allocator, "\r\n");
        }
        if (!has_host) try request_bytes.appendSlice(self.allocator, "host: test.local\r\n");
        if (body.len != 0 and !has_content_length) {
            const content_length = try std.fmt.allocPrint(self.allocator, "content-length: {d}\r\n", .{body.len});
            defer self.allocator.free(content_length);
            try request_bytes.appendSlice(self.allocator, content_length);
        }
        try request_bytes.appendSlice(self.allocator, "connection: close\r\n\r\n");
        try request_bytes.appendSlice(self.allocator, body);

        var input = std.Io.Reader.fixed(request_bytes.items);
        var output = std.Io.Writer.Allocating.init(self.allocator);
        defer output.deinit();
        try server.handleOne(dispatcher(&self.app), self.allocator, &input, &output.writer, self.options);

        const raw = try self.allocator.dupe(u8, output.written());
        errdefer self.allocator.free(raw);
        return parseResponse(self.allocator, raw);
    }

    pub fn get(self: *const TestClient, target: []const u8, headers: []const http.Header) !Response {
        return self.request(.GET, target, headers, "");
    }

    pub fn post(self: *const TestClient, target: []const u8, headers: []const http.Header, body: []const u8) !Response {
        return self.request(.POST, target, headers, body);
    }

    pub fn put(self: *const TestClient, target: []const u8, headers: []const http.Header, body: []const u8) !Response {
        return self.request(.PUT, target, headers, body);
    }

    pub fn patch(self: *const TestClient, target: []const u8, headers: []const http.Header, body: []const u8) !Response {
        return self.request(.PATCH, target, headers, body);
    }

    pub fn delete(self: *const TestClient, target: []const u8, headers: []const http.Header) !Response {
        return self.request(.DELETE, target, headers, "");
    }

    pub fn head(self: *const TestClient, target: []const u8, headers: []const http.Header) !Response {
        return self.request(.HEAD, target, headers, "");
    }
};

fn dispatcher(app: *const application.App) server.Dispatcher {
    return .{ .context = @ptrCast(@constCast(app)), .dispatch = dispatch };
}

fn dispatch(
    context: *anyopaque,
    allocator: std.mem.Allocator,
    request_value: http.Request,
    token: *const @import("../runtime/cancellation.zig").Token,
    request_deadline: *const @import("../runtime/deadline.zig").Deadline,
    io: ?std.Io,
) http.Response {
    const app: *const application.App = @ptrCast(@alignCast(context));
    return app.handleWithRuntime(allocator, request_value, token, request_deadline, io);
}

fn parseResponse(allocator: std.mem.Allocator, raw: []u8) !Response {
    const separator = std.mem.find(u8, raw, "\r\n\r\n") orelse return error.MalformedResponse;
    var lines = std.mem.splitSequence(u8, raw[0..separator], "\r\n");
    const status_line = lines.next() orelse return error.MalformedResponse;
    var status_parts = std.mem.splitScalar(u8, status_line, ' ');
    _ = status_parts.next() orelse return error.MalformedResponse;
    const status_code = try std.fmt.parseInt(u16, status_parts.next() orelse return error.MalformedResponse, 10);
    if (status_code < 100 or status_code > 599) return error.MalformedResponse;
    const status: http.Status = @fromBackingInt(@intCast(status_code));

    var headers: std.ArrayList(http.Header) = .empty;
    errdefer headers.deinit(allocator);
    while (lines.next()) |line| {
        const colon = std.mem.indexOfScalar(u8, line, ':') orelse return error.MalformedResponse;
        const name = line[0..colon];
        const value = std.mem.trimStart(u8, line[colon + 1 ..], " ");
        if (!http.isToken(name) or !http.isHeaderValue(value)) return error.MalformedResponse;
        try headers.append(allocator, .{ .name = name, .value = value });
    }
    return .{
        .allocator = allocator,
        .raw = raw,
        .status = status,
        .headers = try headers.toOwnedSlice(allocator),
        .body = raw[separator + 4 ..],
    };
}

fn parseOwnedResponse(allocator: std.mem.Allocator) !void {
    const raw = try allocator.dupe(u8, "HTTP/1.1 200 OK\r\nx-first: one\r\nx-second: two\r\n\r\nbody");
    errdefer allocator.free(raw);
    var response = try parseResponse(allocator, raw);
    response.deinit();
}

test "TestResponse releases partial header allocations on allocator failure" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, parseOwnedResponse, .{});
}

fn testApp(allocator: std.mem.Allocator) !application.App {
    _ = allocator;
    const handler = struct {
        fn run(ctx: *application.Context) !http.Response {
            return http.Response.text(ctx.request.body);
        }
    }.run;
    return application.App.init(&.{
        .{ .method = .GET, .pattern = "/health", .handler = handler },
        .{ .method = .POST, .pattern = "/echo", .handler = handler },
        .{ .method = .PUT, .pattern = "/echo", .handler = handler },
        .{ .method = .PATCH, .pattern = "/echo", .handler = handler },
        .{ .method = .DELETE, .pattern = "/echo", .handler = handler },
    }, &.{});
}

test "TestClient exercises the real HTTP adapter and owns response bytes" {
    const app = try testApp(std.testing.allocator);
    var client = TestClient.init(std.testing.allocator, app);
    var health = try client.get("/health", &.{});
    defer health.deinit();
    try std.testing.expectEqual(http.Status.ok, health.status);
    try std.testing.expectEqualStrings("", health.body);
    try std.testing.expectEqualStrings("0", health.header("content-length") orelse "");

    var echo = try client.post("/echo", &.{.{ .name = "content-type", .value = "text/plain" }}, "hello");
    defer echo.deinit();
    try std.testing.expectEqual(http.Status.ok, echo.status);
    try std.testing.expectEqualStrings("hello", echo.body);

    var put = try client.put("/echo", &.{}, "replace");
    defer put.deinit();
    try std.testing.expectEqual(http.Status.ok, put.status);
    try std.testing.expectEqualStrings("replace", put.body);

    var patch = try client.patch("/echo", &.{}, "update");
    defer patch.deinit();
    try std.testing.expectEqual(http.Status.ok, patch.status);
    try std.testing.expectEqualStrings("update", patch.body);

    var deleted = try client.delete("/echo", &.{});
    defer deleted.deinit();
    try std.testing.expectEqual(http.Status.ok, deleted.status);

    var head = try client.head("/health", &.{});
    defer head.deinit();
    try std.testing.expectEqual(http.Status.ok, head.status);
    try std.testing.expectEqualStrings("", head.body);
}
