const std = @import("std");
const w = @import("kokow");

test "application composition exposes module routes and typed validation" {
    var settings = @import("../config/settings.zig").Settings{
        .allocator = std.testing.allocator,
        .host = "127.0.0.1",
        .port = 8080,
        .storage_path = try std.testing.allocator.dupe(u8, ".zig-cache/tmp/koko-app-integration"),
        .environment = "test",
        .owns_names = false,
    };
    defer std.testing.allocator.free(settings.storage_path);
    var app = try @import("../app.zig").create(std.testing.allocator, std.testing.io, &settings);
    defer app.deinit();
    var runtime = try app.build();
    defer runtime.deinit() catch unreachable;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const health = runtime.app.handle(arena.allocator(), try w.Request.init(.GET, "/health", &.{}, ""));
    try std.testing.expectEqual(w.Status.ok, health.status);
    try std.testing.expect(std.mem.find(u8, health.body, "ok") != null);

    const invalid = runtime.app.handle(arena.allocator(), try w.Request.init(.POST, "/echo", &.{}, "{}"));
    try std.testing.expectEqual(w.Status.bad_request, invalid.status);

    const ready = runtime.app.handle(arena.allocator(), try w.Request.init(.GET, "/ready", &.{}, ""));
    try std.testing.expectEqual(w.Status.ok, ready.status);
}
