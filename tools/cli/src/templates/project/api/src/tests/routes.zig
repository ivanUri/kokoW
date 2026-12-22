const std = @import("std");
const w = @import("kokow");
const health = @import("../routes/health.zig");

test "health route returns JSON over HTTP" {
    const app = try w.App.init(&.{health.route}, &.{});
    const client = w.TestClient.init(std.testing.allocator, app);
    var response = try client.get("/health", &.{});
    defer response.deinit();
    try std.testing.expectEqual(w.Status.ok, response.status);
    try std.testing.expectEqualStrings("{\"status\":\"ok\"}", response.body);
}

test "OpenAPI document is exposed as a generated artifact" {
    var app = try @import("../app.zig").create(std.testing.allocator, 8080);
    defer app.deinit();
    var runtime = try app.build();
    defer runtime.deinit() catch unreachable;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const request = try w.Request.init(.GET, "/openapi.json", &.{}, "");
    const response = runtime.app.handle(arena.allocator(), request);
    try std.testing.expectEqual(w.Status.ok, response.status);
    try std.testing.expect(std.mem.find(u8, response.body, "HealthService API") != null);
}
