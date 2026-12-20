//! Compare the high-level facade and canonical builder over the same server.
const std = @import("std");
const w = @import("kokow");

const config: w.AppConfig = .{
    .max_body_bytes = 1024,
    .max_workers = 8,
    .queue_capacity = 64,
    .shutdown_timeout_ms = 2000,
};

fn health(ctx: *w.Context) !w.Response {
    return w.Response.json(ctx.allocator, .{ .status = "ok" });
}

fn echo(ctx: *w.Context) !w.Response {
    return w.Response.json(ctx.allocator, .{ .size = ctx.request.body.len });
}

fn slow(ctx: *w.Context) !w.Response {
    try std.Io.sleep(ctx.io orelse return error.IoRequired, .fromMilliseconds(250), .awake);
    return w.Response.text("slow");
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 3) return error.ExpectedPortAndMode;
    const port = try std.fmt.parseInt(u16, args[1], 10);
    if (std.mem.eql(u8, args[2], "high")) {
        var app = try w.Application.initWithOptions(init.gpa, .{ .port = port, .config = config });
        defer app.deinit();
        try app.get("/health", health);
        try app.post("/echo", echo);
        try app.get("/slow", slow);
        return app.runWithSignals(init);
    }
    if (!std.mem.eql(u8, args[2], "low")) return error.InvalidMode;
    var builder = try w.ApplicationBuilder.init(init.gpa, config);
    defer builder.deinit();
    try builder.addRoute(.{ .method = .GET, .pattern = "/health", .handler = health });
    try builder.addRoute(.{ .method = .POST, .pattern = "/echo", .handler = echo });
    try builder.addRoute(.{ .method = .GET, .pattern = "/slow", .handler = slow });
    var runtime = try builder.build();
    defer runtime.deinit() catch {};
    try runtime.start();
    defer runtime.shutdown() catch {};
    var shutdown = w.server.ShutdownController.init(init.io);
    var signals = try w.runtime.signals.ProcessSignals.install(&shutdown);
    defer signals.deinit();
    const address = try std.Io.net.IpAddress.parse("127.0.0.1", port);
    try w.server.serveWithShutdown(init.io, init.gpa, address, runtime.app, w.server.Options.fromConfig(config), &shutdown);
}
