const std = @import("std");
const w = @import("kokow");

fn hello(_: *w.Context) !w.Response {
    return w.Response.text("hello from minimal KokoW");
}

pub fn main(init: std.process.Init) !void {
    const address = try std.Io.net.IpAddress.parse("127.0.0.1", 8082);
    var builder = try w.ApplicationBuilder.init(init.gpa, .{});
    try builder.addRoute(.{ .method = .GET, .pattern = "/", .handler = hello, .operation_id = "hello" });
    var runtime = builder.build() catch |err| {
        builder.deinit();
        return err;
    };
    builder.deinit();
    defer runtime.deinit() catch unreachable;
    try runtime.start();
    defer runtime.shutdown() catch {};
    try w.server.serve(init.io, init.gpa, address, runtime.app, w.server.Options.fromConfig(runtime.config));
}
