const std = @import("std");
const w = @import("kokow");

fn health(ctx: *w.Context) !w.Response {
    return ctx.json(.{ .ok = true });
}

pub fn register(app: *w.Application, _: std.mem.Allocator) !void {
    try app.get("/health", health);
}

test "health answers" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var app = try w.Application.init(arena.allocator());
    defer app.deinit();
    try register(&app, arena.allocator());
    var runtime = try app.build();
    defer runtime.deinit() catch {};
    const client = w.testing.TestClient.init(std.testing.allocator, runtime.app);
    var response = try client.get("/health", &.{});
    defer response.deinit();
    try std.testing.expectEqual(w.Status.ok, response.status);
}
