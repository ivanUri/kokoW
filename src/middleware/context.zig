//! Request context shared by middleware and application handlers.
const std = @import("std");
const http = @import("../http/root.zig");
const params = @import("../routing/params.zig");
const path = @import("../routing/path.zig");
const services = @import("../services/registry.zig");
const cancellation = @import("../runtime/cancellation.zig");
const deadline = @import("../runtime/deadline.zig");

/// Context borrows request bytes and the service registry. The request arena
/// and registry owner must outlive the handler/middleware chain invocation.
pub const Context = struct {
    allocator: std.mem.Allocator,
    request: http.Request,
    params: params.Params = .{},
    query_params: path.QueryParams = .{},
    operation_id: ?[]const u8 = null,
    /// Borrowed identity assigned by an authentication middleware. The
    /// security adapter owns authentication semantics; handlers only observe
    /// the current principal for this request.
    principal: ?[]const u8 = null,
    /// Borrowed runtime correlation id. Empty means instrumentation is off.
    request_id: []const u8 = "",
    /// Borrowed trace identifiers; empty when no valid traceparent was sent.
    trace_id: []const u8 = "",
    span_id: []const u8 = "",
    services: ?*const services.Registry = null,
    cancellation: ?*const cancellation.Token = null,
    deadline: ?*const deadline.Deadline = null,
    io: ?std.Io = null,

    pub fn param(self: *const Context, name: []const u8) ?[]const u8 {
        return self.params.get(name);
    }

    /// Return a borrowed request header without copying or normalizing its
    /// value. Repeated header semantics remain available through request.
    pub fn header(self: *const Context, name: []const u8) ?[]const u8 {
        return self.request.header(name);
    }

    /// Returns a borrowed cookie value from the request's Cookie header. The
    /// parser does not allocate or decode cookie values; applications that use
    /// a signed/encoded cookie remain responsible for that policy.
    pub fn cookie(self: *const Context, name: []const u8) ?[]const u8 {
        return self.request.cookie(name);
    }

    /// High-level response helpers are thin wrappers over the canonical HTTP
    /// response constructors. JSON uses the request-scoped dispatch allocator
    /// already owned by the runtime.
    pub fn text(_: *const Context, body: []const u8) http.Response {
        return http.Response.text(body);
    }

    pub fn html(_: *const Context, body: []const u8) http.Response {
        return http.Response.html(body);
    }

    pub fn json(self: *const Context, value: anytype) !http.Response {
        return http.Response.json(self.allocator, value);
    }

    /// Parse JSON into request-allocator-owned storage. The caller owns the
    /// returned Parsed value and must call deinit when it is no longer used.
    pub fn parseJson(self: *const Context, comptime T: type) !std.json.Parsed(T) {
        return self.request.parseJson(self.allocator, T);
    }

    pub fn redirect(self: *const Context, location: []const u8) !http.Response {
        return self.redirectWithStatus(location, .see_other);
    }

    pub fn redirectWithStatus(self: *const Context, location: []const u8, status: http.Status) !http.Response {
        switch (status) {
            .moved_permanently, .found, .see_other, .temporary_redirect, .permanent_redirect => {},
            else => return error.InvalidRedirectStatus,
        }
        if (location.len == 0 or !http.isHeaderValue(location)) return error.InvalidRedirectLocation;
        const headers = try self.allocator.alloc(http.Header, 1);
        headers[0] = .{ .name = "location", .value = location };
        return .{ .status = status, .headers = headers };
    }

    /// Looks up a request-scoped decoded query value without allocating.
    /// Storage is bounded and owned by this context for the handler lifetime.
    pub fn query(self: *const Context, name: []const u8) ?[]const u8 {
        return self.query_params.get(name);
    }

    /// Parse an URL-encoded body into caller-owned bounded storage. The form
    /// remains borrowed from that storage for the current handler invocation.
    pub fn parseForm(self: *const Context, output: *http.Form) !void {
        return http.form.parse(self.request, output, .{});
    }

    pub fn parseFormWithLimits(self: *const Context, output: *http.Form, limits: http.FormLimits) !void {
        return http.form.parse(self.request, output, limits);
    }

    /// Parse bounded multipart parts into caller-owned output slots. File
    /// persistence and filename policy remain outside the context boundary.
    pub fn parseMultipart(self: *const Context, output: []http.MultipartPart, limits: http.MultipartLimits) ![]http.MultipartPart {
        return http.multipart.parse(self.request, output, limits);
    }

    pub fn file(_: *const Context, content_type: []const u8, body: http.response.FileBody) http.Response {
        return http.Response.file(content_type, body);
    }

    pub fn stream(_: *const Context, content_type: []const u8, body: http.BodyStream) http.Response {
        return http.Response.streaming(content_type, body);
    }

    pub fn service(self: *const Context, comptime T: type) ?*T {
        const registry = self.services orelse return null;
        return registry.resolve(T);
    }

    pub fn check(self: *const Context) !void {
        if (self.cancellation) |token| try token.check();
        if (self.deadline) |value| if (value.when != null)
            try value.check(self.io orelse return error.DeadlineUnavailable);
    }
};

test "context exposes route params without owning request storage" {
    var context: Context = .{ .allocator = std.testing.allocator, .request = undefined };
    context.params.values[0] = .{ .name = "id", .value = "42" };
    context.params.len = 1;
    try std.testing.expectEqualStrings("42", context.param("id").?);
}

test "context response helpers reuse canonical response ownership" {
    var context: Context = .{ .allocator = std.testing.allocator, .request = undefined };
    try std.testing.expectEqualStrings("text/html; charset=utf-8", context.html("<p>x</p>").content_type);
    try std.testing.expectEqualStrings("hello", context.text("hello").body);
    const json = try context.json(.{ .ok = true });
    defer std.testing.allocator.free(json.body);
    try std.testing.expectEqualStrings("{\"ok\":true}", json.body);
    const redirect = try context.redirect("/login");
    defer std.testing.allocator.free(redirect.headers);
    try std.testing.expectEqual(http.Status.see_other, redirect.status);
    try std.testing.expectEqualStrings("/login", redirect.headers[0].value);
    try std.testing.expectError(error.InvalidRedirectStatus, context.redirectWithStatus("/login", .ok));
    try std.testing.expectError(error.InvalidRedirectLocation, context.redirectWithStatus("/bad\r\n", .see_other));
}

test "context exposes typed request and body-boundary helpers" {
    const request = try http.Request.init(.POST, "/submit", &.{
        .{ .name = "X-Request-Id", .value = "req-1" },
        .{ .name = "content-type", .value = "application/x-www-form-urlencoded" },
    }, "name=Alice");
    var context: Context = .{ .allocator = std.testing.allocator, .request = request };
    try std.testing.expectEqualStrings("req-1", context.header("x-request-id").?);
    var form: http.Form = .{};
    try context.parseForm(&form);
    try std.testing.expectEqualStrings("Alice", form.get("name").?);

    const json_request = try http.Request.init(.POST, "/json", &.{}, "{\"value\":42}");
    context.request = json_request;
    const parsed = try context.parseJson(struct { value: u32 });
    defer parsed.deinit();
    try std.testing.expectEqual(@as(u32, 42), parsed.value.value);

    const stream_response = context.stream("text/plain", .{
        .context = undefined,
        .write = struct {
            fn write(_: *anyopaque, _: *std.Io.Writer) anyerror!void {}
        }.write,
    });
    try std.testing.expect(stream_response.stream != null);
}
