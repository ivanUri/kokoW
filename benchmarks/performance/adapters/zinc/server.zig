//! Standalone Zinc application for the KokoW Performance Lab.
const std = @import("std");
const zinc = @import("zinc");

const template_body = "<main><h1>KokoW</h1><p>benchmark</p></main>";
const dynamic_body = "<main><h1>Koko &lt;performance&gt;</h1><p>A &amp; B</p><ul><li>&lt;alpha&gt;</li><li>βeta &amp; gamma</li></ul><footer>ok</footer></main>";
const alternate_dynamic_body = "<main><h1>Koko Ω</h1><p>C &lt; D</p><ul><li>ωmega &amp; delta</li></ul></main>";
const static_body = "<!doctype html><title>KokoW static</title>";

fn text(ctx: *zinc.Context) !void {
    try ctx.text("hello from kokow", .{});
}
fn empty(ctx: *zinc.Context) !void {
    try ctx.text("", .{});
}
fn headers(ctx: *zinc.Context) !void {
    try ctx.header("x-kokow-perf", "present");
    try ctx.text("headers-ok", .{});
}
fn json(ctx: *zinc.Context) !void {
    try ctx.json(.{ .status = "ok" }, .{});
}
fn echo(ctx: *zinc.Context) !void {
    const body = ctx.requestBody();
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(body, &digest, .{});
    const hex = std.fmt.bytesToHex(digest, .lower);
    try ctx.json(.{ .size = body.len, .sha256 = &hex }, .{});
}
fn parameter(ctx: *zinc.Context) !void {
    try ctx.text(ctx.param("id"), .{});
}
fn wildcard(ctx: *zinc.Context) !void {
    try ctx.text(ctx.param("path"), .{});
}
fn query(ctx: *zinc.Context) !void {
    try ctx.text(ctx.queryParam("value"), .{});
}
fn render(ctx: *zinc.Context) !void {
    try ctx.html(template_body, .{});
}
fn renderDynamic(ctx: *zinc.Context) !void {
    try ctx.html(if (std.mem.eql(u8, ctx.queryParam("variant"), "omega")) alternate_dynamic_body else dynamic_body, .{});
}
fn staticPage(ctx: *zinc.Context) !void {
    try ctx.html(static_body, .{});
}
fn stream(ctx: *zinc.Context) !void {
    try ctx.html(template_body, .{});
}
fn streamDynamic(ctx: *zinc.Context) !void {
    try ctx.html(if (std.mem.eql(u8, ctx.queryParam("variant"), "omega")) alternate_dynamic_body else dynamic_body, .{});
}
fn sized(ctx: *zinc.Context) !void {
    const raw = ctx.param("bytes");
    const size = std.fmt.parseInt(usize, raw, 10) catch return ctx.text("invalid size", .{ .status = .bad_request });
    if (size == 0 or size > 1024 * 1024) return ctx.text("size out of range", .{ .status = .bad_request });
    const body = try ctx.allocator.alloc(u8, size);
    @memset(body, 'x');
    defer ctx.allocator.free(body);
    try ctx.html(body, .{});
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 2) return error.ExpectedPort;
    const port = try std.fmt.parseInt(u16, args[1], 10);
    if (port == 0) return error.InvalidPort;
    var engine = try zinc.init(.{ .addr = "127.0.0.1", .port = port, .allocator = init.gpa, .num_threads = 8, .max_conn = 256, .body_buffer_len = 1024 * 1024 });
    defer engine.deinit();
    const router = engine.getRouter();
    try router.get("/health", json);
    try router.get("/plaintext", text);
    try router.get("/empty", empty);
    try router.get("/headers", headers);
    try router.get("/json", json);
    try router.post("/echo", echo);
    try router.get("/route/:id", parameter);
    try router.get("/wild/*path", wildcard);
    try router.get("/query", query);
    try router.get("/render", render);
    try router.get("/render/dynamic", renderDynamic);
    try router.get("/render/size/:bytes", sized);
    try router.get("/static", staticPage);
    try router.get("/stream", stream);
    try router.get("/stream/dynamic", streamDynamic);
    try engine.run();
}
