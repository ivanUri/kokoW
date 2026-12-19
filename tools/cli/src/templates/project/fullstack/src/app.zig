const std = @import("std");
const w = @import("kokow");
const health = @import("routes/health.zig");

/// Compose HTTP routes here. main.zig only starts the process.
pub fn create(allocator: std.mem.Allocator, port: u16) !w.Application {
    var app = try w.Application.initWithOptions(allocator, .{ .port = port });
    errdefer app.deinit();
    try app.builder.addRoute(health.route);
    return app;
}
