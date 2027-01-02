//! Engine-independent HTTP request values.
const std = @import("std");
const validation = @import("validation.zig");
const headers = @import("headers.zig");

pub const Method = headers.Method;
pub const Header = headers.Header;
pub const max_target_bytes = headers.max_target_bytes;

/// Request byte slices are borrowed from the dispatch/transport buffer.
/// The request owns no allocation and is valid only for the current dispatch.
pub const Request = struct {
    method: Method,
    target: []const u8,
    path: []const u8,
    query: []const u8,
    headers: []const Header,
    body: []const u8,
    /// Runtime metadata, never serialized and never read from the wire.
    request_id: []const u8 = "",
    /// Borrowed W3C trace identifiers accepted by the runtime.
    trace_id: []const u8 = "",
    span_id: []const u8 = "",
    /// Address of the socket peer. Behind a reverse proxy this is the proxy.
    peer: ?std.Io.net.IpAddress = null,

    /// Validates origin-form syntax and retains borrowed slices without decoding.
    /// The caller must keep target, headers, and body alive until dispatch ends.
    pub fn init(method: Method, target: []const u8, header_list: []const Header, body: []const u8) !Request {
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
            .headers = header_list,
            .body = body,
        };
    }

    fn isHex(c: u8) bool {
        return switch (c) {
            '0'...'9', 'a'...'f', 'A'...'F' => true,
            else => false,
        };
    }

    /// Return the first matching value, case-insensitively.
    /// Repeated fields remain observable through `headers` when their order
    /// or combined semantics matter.
    pub fn header(self: Request, name: []const u8) ?[]const u8 {
        for (self.headers) |h| {
            if (std.ascii.eqlIgnoreCase(h.name, name)) return h.value;
        }
        return null;
    }

    /// Return the first borrowed cookie value with the requested name. Cookie
    /// values remain encoded and are never copied; callers own any validation,
    /// signing or decoding policy beyond the header grammar.
    pub fn cookie(self: Request, name: []const u8) ?[]const u8 {
        if (name.len == 0) return null;
        const header_value = self.header("cookie") orelse return null;
        var parts = std.mem.splitScalar(u8, header_value, ';');
        while (parts.next()) |part| {
            const pair = std.mem.trim(u8, part, " \t");
            const equals = std.mem.indexOfScalar(u8, pair, '=') orelse continue;
            if (std.mem.eql(u8, std.mem.trim(u8, pair[0..equals], " \t"), name))
                return std.mem.trim(u8, pair[equals + 1 ..], " \t");
        }
        return null;
    }

    /// Allocates parsed JSON through `allocator`; the returned Parsed value
    /// owns its allocations and must be deinitialized by the caller.
    pub fn parseJson(self: Request, allocator: std.mem.Allocator, comptime T: type) !std.json.Parsed(T) {
        if (!validation.nestingWithinLimit(self.body)) return error.JsonTooDeep;
        return std.json.parseFromSlice(T, allocator, self.body, .{
            .allocate = .alloc_always,
        });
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

test "request parses typed JSON with caller-owned lifetime" {
    const allocator = std.testing.allocator;
    const r = try Request.init(.POST, "/", &.{}, "{\"value\":42}");
    const parsed = try r.parseJson(allocator, struct { value: u32 });
    defer parsed.deinit();
    try std.testing.expectEqual(@as(u32, 42), parsed.value.value);
}

test "request cookie lookup is borrowed and allocation-free" {
    const request = try Request.init(.GET, "/", &.{.{ .name = "Cookie", .value = "session=abc; theme=dark" }}, "");
    try std.testing.expectEqualStrings("abc", request.cookie("session").?);
    try std.testing.expectEqualStrings("dark", request.cookie("theme").?);
    try std.testing.expect(request.cookie("missing") == null);
}
