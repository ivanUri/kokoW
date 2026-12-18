//! Engine-independent HTTP values. Request bytes live for one dispatch only.
const std = @import("std");

pub const Method = std.http.Method;
pub const Status = std.http.Status;
pub const Header = std.http.Header;
pub const max_target_bytes = 4096;

pub fn isToken(bytes: []const u8) bool {
    if (bytes.len == 0) return false;
    for (bytes) |c| switch (c) {
        'a'...'z', 'A'...'Z', '0'...'9', '!', '#', '$', '%', '&', '\'', '*', '+', '-', '.', '^', '_', '`', '|', '~' => {},
        else => return false,
    };
    return true;
}

pub fn isHeaderValue(bytes: []const u8) bool {
    for (bytes) |c| {
        if ((c < 32 and c != '\t') or c == 127) return false;
    }
    return true;
}

fn isHex(c: u8) bool {
    return switch (c) {
        '0'...'9', 'a'...'f', 'A'...'F' => true,
        else => false,
    };
}

/// Raw origin-form target. Deliberately does not URL-decode or normalize paths.
/// Encoded slashes are not separators; applications must decode intentionally.
pub const Request = struct {
    method: Method,
    target: []const u8,
    path: []const u8,
    query: []const u8,
    headers: []const Header,
    body: []const u8,

    pub fn init(method: Method, target: []const u8, headers: []const Header, body: []const u8) !Request {
        if (target.len == 0 or target.len > max_target_bytes or target[0] != '/') return error.InvalidTarget;
        var i: usize = 0;
        while (i < target.len) : (i += 1) {
            const c = target[i];
            if (c <= 32 or c >= 127 or c == '#' or c == '\\') return error.InvalidTarget;
            if (c == '%') {
                if (i + 2 >= target.len or !isHex(target[i + 1]) or !isHex(target[i + 2])) return error.InvalidTarget;
                i += 2;
            }
        }
        const q = std.mem.findScalar(u8, target, '?') orelse target.len;
        return .{
            .method = method,
            .target = target,
            .path = target[0..q],
            .query = if (q < target.len) target[q + 1 ..] else "",
            .headers = headers,
            .body = body,
        };
    }

    /// First header value, case-insensitive. Inspect headers directly when
    /// repeated fields are semantically significant.
    pub fn header(self: Request, name: []const u8) ?[]const u8 {
        for (self.headers) |h| {
            if (std.ascii.eqlIgnoreCase(h.name, name)) return h.value;
        }
        return null;
    }

    pub fn parseJson(self: Request, allocator: std.mem.Allocator, comptime T: type) !std.json.Parsed(T) {
        return std.json.parseFromSlice(T, allocator, self.body, .{
            .allocate = .alloc_always,
        });
    }
};

/// Response data is borrowed until transport serialization finishes.
/// Allocate dynamic payloads using the dispatch allocator (not stack locals).
pub const BodyStream = struct {
    context: *anyopaque,
    write: *const fn (*anyopaque, *std.Io.Writer) anyerror!void,
};

pub const Response = struct {
    status: Status = .ok,
    content_type: []const u8 = "text/plain; charset=utf-8",
    body: []const u8 = "",
    headers: []const Header = &.{},
    stream: ?BodyStream = null,

    pub fn text(body: []const u8) Response {
        return .{ .body = body };
    }

    pub fn html(body: []const u8) Response {
        return .{ .body = body, .content_type = "text/html; charset=utf-8" };
    }

    pub fn json(allocator: std.mem.Allocator, value: anytype) !Response {
        return .{
            .content_type = "application/json",
            .body = try std.json.Stringify.valueAlloc(allocator, value, .{}),
        };
    }

    pub fn withStatus(self: Response, status: Status) Response {
        var result = self;
        result.status = status;
        return result;
    }

    pub fn streaming(content_type: []const u8, stream: BodyStream) Response {
        return .{ .content_type = content_type, .stream = stream };
    }
};

test "request splits query without decoding" {
    const r = try Request.init(.GET, "/assets/a%2Fb?q=hello", &.{.{ .name = "Accept", .value = "text/plain" }}, "");
    try std.testing.expectEqualStrings("/assets/a%2Fb", r.path);
    try std.testing.expectEqualStrings("q=hello", r.query);
    try std.testing.expectEqualStrings("text/plain", r.header("accept").?);
    try std.testing.expectError(error.InvalidTarget, Request.init(.GET, "http://example.com/", &.{}, ""));
    try std.testing.expectError(error.InvalidTarget, Request.init(.GET, "/a%xy", &.{}, ""));
    try std.testing.expectError(error.InvalidTarget, Request.init(.GET, "/a#fragment", &.{}, ""));
    try std.testing.expectError(error.InvalidTarget, Request.init(.GET, "/a\r\nb", &.{}, ""));
}

test "JSON typed request and response" {
    const allocator = std.testing.allocator;
    const r = try Request.init(.POST, "/", &.{}, "{\"value\":42}");
    const parsed = try r.parseJson(allocator, struct { value: u32 });
    defer parsed.deinit();
    const response = try Response.json(allocator, parsed.value);
    defer allocator.free(response.body);
    try std.testing.expectEqualStrings("{\"value\":42}", response.body);
    try std.testing.expectEqualStrings("application/json", response.content_type);
}

test "header token and value checks" {
    try std.testing.expect(isToken("x-request-id"));
    try std.testing.expect(!isToken("Content Type"));
    try std.testing.expect(!isHeaderValue("value\r\nX-Evil: 1"));
}
