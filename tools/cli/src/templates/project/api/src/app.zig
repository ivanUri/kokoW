const std = @import("std");
const w = @import("kokow");
const health = @import("routes/health.zig");
const greeting = @import("routes/greeting.zig");
const openapi = @import("routes/openapi.zig");

/// Compose HTTP routes here. main.zig only starts the process.
pub fn create(allocator: std.mem.Allocator, port: u16) !w.Application {
    var app = try w.Application.initWithOptions(allocator, .{ .port = port });
    errdefer app.deinit();
    try app.builder.addRoute(health.route);
    try app.get("/hello", greeting.hello);
    try app.post("/echo", greeting.echo);
    try app.get("/openapi.json", openapi.handle);
    return app;
}
