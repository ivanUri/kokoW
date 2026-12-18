//! Unit-level coverage for public HTTP, routing and response contracts.
const std = @import("std");
const w = @import("kokow");

test "request contract preserves encoded path and query boundaries" {
    const request = try w.Request.init(.GET, "/files/a%2Fb?download=1", &.{}, "");
    try std.testing.expectEqualStrings("/files/a%2Fb", request.path);
    try std.testing.expectEqualStrings("download=1", request.query);
    try std.testing.expectError(error.InvalidTarget, w.Request.init(.GET, "/bad%2", &.{}, ""));
}

test "route matcher keeps static routes ahead of parameters" {
    const static = w.routing.match("/users/me", "/users/me");
    const parameter = w.routing.match("/users/:id", "/users/me");
    try std.testing.expect(static != null);
    try std.testing.expectEqualStrings("me", parameter.?.get("id").?);
    try std.testing.expect((try w.routing.validate("/users/me")) >
        (try w.routing.validate("/users/:id")));
}

test "response JSON is caller-owned" {
    const response = try w.Response.json(std.testing.allocator, .{ .ok = true });
    defer std.testing.allocator.free(response.body);
    try std.testing.expectEqualStrings("application/json", response.content_type);
    try std.testing.expectEqualStrings("{\"ok\":true}", response.body);
}
