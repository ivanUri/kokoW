const std = @import("std");
const w = @import("kokow");
const health = @import("../routes/health.zig");

test "health route returns JSON over HTTP" {
    const app = try w.App.init(&.{.{ .method = .GET, .pattern = "/health", .handler = health.handle }}, &.{});
    const client = w.TestClient.init(std.testing.allocator, app);
    var response = try client.get("/health", &.{});
    defer response.deinit();
    try std.testing.expectEqual(w.Status.ok, response.status);
    try std.testing.expectEqualStrings("{\"status\":\"ok\"}", response.body);
}
