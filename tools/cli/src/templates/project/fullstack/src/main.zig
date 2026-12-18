const std = @import("std");
const w = @import("kokow");

fn health(ctx: *w.Context) !w.Response {
    return w.Response.json(ctx.allocator, .{ .status = "ok", .frontend = "frontend/src/client.ts" });
}

pub fn main(init: std.process.Init) !void {
    var app = try w.Application.init(init.gpa);
    defer app.deinit();
    try app.get("/health", health);
    try app.run(init);
}
