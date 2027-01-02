const std = @import("std");
const w = @import("kokow");

fn hello(ctx: *w.Context) !w.Response {
    return w.Response.json(ctx.allocator, .{ .hello = ctx.param("name").? });
}

const routes = [_]w.Route{
    .{ .method = .GET, .pattern = "/hello/:name", .handler = hello, .operation_id = "hello" },
};

pub fn main(init: std.process.Init) !void {
    const app = try w.App.init(&routes, &.{});
    const address = try std.Io.net.IpAddress.parse("127.0.0.1", 8080);
    try w.server.serve(init.io, init.gpa, address, app, .{});
}
