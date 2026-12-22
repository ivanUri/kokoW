//! Native application used only by the KokoW Performance Lab.
const std = @import("std");
const w = @import("kokow");

const PageModel = struct {};
const Page = w.Template("<main><h1>KokoW</h1><p>benchmark</p></main>", PageModel);
const Static = w.web.template.StaticPage("<!doctype html><title>KokoW static</title>");

fn health(ctx: *w.Context) !w.Response {
    return ctx.json(.{ .status = "ok" });
}

fn plaintext(ctx: *w.Context) !w.Response {
    return ctx.text("hello from kokow");
}

fn empty(ctx: *w.Context) !w.Response {
    return ctx.text("");
}

fn headers(_: *w.Context) !w.Response {
    return .{ .body = "headers-ok", .headers = &.{.{ .name = "x-kokow-perf", .value = "present" }} };
}

fn json(ctx: *w.Context) !w.Response {
    return ctx.json(.{ .status = "ok" });
}

fn echo(ctx: *w.Context) !w.Response {
    return ctx.json(.{ .size = ctx.request.body.len });
}

fn parameter(ctx: *w.Context) !w.Response {
    return ctx.text(ctx.param("id") orelse "missing");
}

fn wildcard(ctx: *w.Context) !w.Response {
    return ctx.text(ctx.param("path") orelse "missing");
}

fn query(ctx: *w.Context) !w.Response {
    return ctx.text(ctx.query("value") orelse "missing");
}

fn render(ctx: *w.Context) !w.Response {
    return Page.response(ctx.allocator, &.{});
}

fn renderSized(ctx: *w.Context) !w.Response {
    const raw_size = ctx.param("bytes") orelse return ctx.text("missing size").withStatus(.bad_request);
    const size = std.fmt.parseInt(usize, raw_size, 10) catch return ctx.text("invalid size").withStatus(.bad_request);
    if (size == 0 or size > 1024 * 1024) return ctx.text("size out of range").withStatus(.bad_request);
    const body = try ctx.allocator.alloc(u8, size);
    @memset(body, 'x');
    return ctx.html(body);
}

fn staticPage(_: *w.Context) !w.Response {
    return Static.response();
}

fn stream(ctx: *w.Context) !w.Response {
    return Page.streaming(ctx.allocator, .{});
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 2) return error.ExpectedPort;
    const port = try std.fmt.parseInt(u16, args[1], 10);
    if (port == 0) return error.InvalidPort;

    var app = try w.Application.initWithOptions(init.gpa, .{
        .port = port,
        .config = .{ .max_body_bytes = 1024 * 1024, .max_workers = 8, .queue_capacity = 256, .read_timeout_ms = 10_000, .write_timeout_ms = 10_000, .shutdown_timeout_ms = 2_000 },
    });
    defer app.deinit();
    try app.get("/health", health);
    try app.get("/plaintext", plaintext);
    try app.get("/empty", empty);
    try app.get("/headers", headers);
    try app.get("/json", json);
    try app.post("/echo", echo);
    try app.get("/route/:id", parameter);
    try app.get("/wild/*path", wildcard);
    try app.get("/query", query);
    try app.get("/render", render);
    try app.get("/render/size/:bytes", renderSized);
    try app.get("/static", staticPage);
    try app.get("/stream", stream);
    try app.runWithSignals(init);
}
