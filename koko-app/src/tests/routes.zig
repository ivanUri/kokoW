const std = @import("std");
const w = @import("kokow");

test "OpenAPI document is exposed" {
    var settings = @import("../config/settings.zig").Settings{
        .allocator = std.testing.allocator,
        .host = "127.0.0.1",
        .port = 8080,
        .storage_path = try std.testing.allocator.dupe(u8, ".zig-cache/tmp/koko-app-routes"),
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
    const response = runtime.app.handle(arena.allocator(), try w.Request.init(.GET, "/openapi.json", &.{}, ""));
    try std.testing.expectEqual(w.Status.ok, response.status);
    try std.testing.expect(std.mem.find(u8, response.body, "KokoAppService API") != null);
    try std.testing.expect(std.mem.find(u8, response.body, "/v1/items/{id}") != null);
}
