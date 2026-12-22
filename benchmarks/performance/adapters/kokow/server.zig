//! Native application used only by the KokoW Performance Lab.
const std = @import("std");
const w = @import("kokow");

const PageModel = struct {};
const Page = w.Template("<main><h1>KokoW</h1><p>benchmark</p></main>", PageModel);
const DynamicItem = struct { name: []const u8 };
const DynamicPageModel = struct { title: []const u8, note: ?[]const u8, items: []const DynamicItem, show_footer: bool };
const DynamicPage = w.Template("<main><h1>{{ title }}</h1>{% if note %}<p>{{ note }}</p>{% endif %}<ul>{% for item in items %}<li>{{ item.name }}</li>{% endfor %}</ul>{% if show_footer %}<footer>ok</footer>{% endif %}</main>", DynamicPageModel);
const dynamic_items = [_]DynamicItem{ .{ .name = "<alpha>" }, .{ .name = "βeta & gamma" } };
const alternate_items = [_]DynamicItem{.{ .name = "ωmega & delta" }};
const dynamic_model = DynamicPageModel{ .title = "Koko <performance>", .note = "A & B", .items = &dynamic_items, .show_footer = true };
const alternate_model = DynamicPageModel{ .title = "Koko Ω", .note = "C < D", .items = &alternate_items, .show_footer = false };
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
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(ctx.request.body, &digest, .{});
    const hex = std.fmt.bytesToHex(digest, .lower);
    return ctx.json(.{ .size = ctx.request.body.len, .sha256 = &hex });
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

fn renderDynamic(ctx: *w.Context) !w.Response {
    return DynamicPage.response(ctx.allocator, if (std.mem.eql(u8, ctx.query("variant") orelse "alpha", "omega")) &alternate_model else &dynamic_model);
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

fn streamDynamic(ctx: *w.Context) !w.Response {
    return DynamicPage.streaming(ctx.allocator, if (std.mem.eql(u8, ctx.query("variant") orelse "alpha", "omega")) alternate_model else dynamic_model);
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
    try app.get("/render/dynamic", renderDynamic);
    try app.get("/render/size/:bytes", renderSized);
    try app.get("/static", staticPage);
    try app.get("/stream", stream);
    try app.get("/stream/dynamic", streamDynamic);
    // The benchmark fixture opts out of the runtime's conservative per-
    // connection request cap so keep-alive measurements do not confound
    // connection reuse with an adapter-forced close. `http.connection-churn`
    // still sends an explicit close header for the contrasting workload.
    var runtime = try app.build();
    defer runtime.deinit() catch {};
    try runtime.start();
    defer runtime.shutdown() catch {};
    const address = try std.Io.net.IpAddress.parse("127.0.0.1", port);
    var server_options = w.server.Options.fromConfig(runtime.config);
    server_options.max_requests_per_connection = null;
    try w.server.serve(init.io, init.gpa, address, runtime.app, server_options);
}
