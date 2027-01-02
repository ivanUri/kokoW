const std = @import("std");
const w = @import("kokow");
const controller = @import("controller.zig");
const __TYPE__Service = @import("service.zig").__TYPE__Service;

/// `allocator` lives as long as the application.
pub fn register(app: *w.Application, allocator: std.mem.Allocator) !void {
    const service = try allocator.create(__TYPE__Service);
    service.* = .{};
    try app.provide(__TYPE__Service, service);
    try controller.register(app);
}

test "__NAME__ can be created and read back" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var app = try w.Application.init(arena.allocator());
    defer app.deinit();
    try register(&app, arena.allocator());
    var runtime = try app.build();
    defer runtime.deinit() catch {};
    const client = w.testing.TestClient.init(std.testing.allocator, runtime.app);

    var created = try client.post("/__NAME__", &.{.{ .name = "content-type", .value = "application/json" }}, "{\"name\":\"first\"}");
    defer created.deinit();
    try std.testing.expectEqual(w.Status.created, created.status);

    var found = try client.get("/__NAME__/1", &.{});
    defer found.deinit();
    try std.testing.expectEqualStrings("{\"id\":1,\"name\":\"first\"}", found.body);

    var missing = try client.get("/__NAME__/2", &.{});
    defer missing.deinit();
    try std.testing.expectEqual(w.Status.not_found, missing.status);

    var invalid = try client.post("/__NAME__", &.{}, "{\"name\":\"\"}");
    defer invalid.deinit();
    try std.testing.expectEqual(w.Status.bad_request, invalid.status);
}
