const std = @import("std");
const w = @import("kokow");

fn hello(ctx: *w.Context) !w.Response {
    return w.Response.json(ctx.allocator, .{ .message = "hello from KokoW" });
}

fn echo(ctx: *w.Context) !w.Response {
    const input = ctx.request.parseJson(ctx.allocator, struct { message: []const u8 }) catch
        return w.Response.text("invalid JSON").withStatus(.bad_request);
    defer input.deinit();
    return w.Response.json(ctx.allocator, input.value);
}

pub fn main(init: std.process.Init) !void {
    var app = try w.Application.init(init.gpa);
    defer app.deinit();
    try app.get("/hello", hello);
    try app.post("/echo", echo);
    try app.run(init);
}
