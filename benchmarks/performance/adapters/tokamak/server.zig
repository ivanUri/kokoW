//! Standalone Tokamak application for the KokoW Performance Lab.
const std = @import("std");
const tk = @import("tokamak");

const template_body = "<main><h1>KokoW</h1><p>benchmark</p></main>";
const dynamic_body = "<main><h1>Koko &lt;performance&gt;</h1><p>A &amp; B</p><ul><li>&lt;alpha&gt;</li><li>βeta &amp; gamma</li></ul><footer>ok</footer></main>";
const alternate_dynamic_body = "<main><h1>Koko Ω</h1><p>C &lt; D</p><ul><li>ωmega &amp; delta</li></ul></main>";
const static_body = "<!doctype html><title>KokoW static</title>";

fn text() []const u8 {
    return "hello from kokow";
}
fn empty() []const u8 {
    return "";
}
fn json() struct { status: []const u8 } {
    return .{ .status = "ok" };
}

fn headers(res: *tk.Response) !void {
    res.content_type = .TEXT;
    res.header("x-kokow-perf", "present");
    res.body = "headers-ok";
}

fn echo(res: *tk.Response, body: []const u8) !void {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(body, &digest, .{});
    const hex = std.fmt.bytesToHex(digest, .lower);
    try res.json(.{ .size = body.len, .sha256 = &hex }, .{});
}

fn parameter(id: []const u8) []const u8 {
    return id;
}

fn wildcard(req: *tk.Request) []const u8 {
    const prefix = "/wild/";
    return if (std.mem.startsWith(u8, req.url.path, prefix)) req.url.path[prefix.len..] else "missing";
}

fn query(values: struct { value: []const u8 }) []const u8 {
    return values.value;
}

fn render(res: *tk.Response) !void {
    res.content_type = .HTML;
    res.body = template_body;
}

fn renderDynamic(req: *tk.Request, res: *tk.Response) !void {
    res.content_type = .HTML;
    const query_params = try req.query();
    res.body = if (std.mem.eql(u8, query_params.get("variant") orelse "alpha", "omega")) alternate_dynamic_body else dynamic_body;
}

fn renderSized(res: *tk.Response, raw_size: []const u8) !void {
    const size = std.fmt.parseInt(usize, raw_size, 10) catch return badRequest(res, "invalid size");
    if (size == 0 or size > 1024 * 1024) return badRequest(res, "size out of range");
    const body = try res.arena.alloc(u8, size);
    @memset(body, 'x');
    res.content_type = .HTML;
    res.body = body;
}

fn staticPage(res: *tk.Response) !void {
    res.content_type = .HTML;
    res.body = static_body;
}

fn explicitNotFound(res: *tk.Response) !void {
    res.status = 404;
    res.content_type = .TEXT;
    res.body = "Not found";
}

fn stream(res: *tk.Response) !void {
    res.content_type = .HTML;
    const midpoint = template_body.len / 2;
    try res.chunk(template_body[0..midpoint]);
    try res.chunk(template_body[midpoint..]);
    try res.write();
}

fn streamDynamic(req: *tk.Request, res: *tk.Response) !void {
    res.content_type = .HTML;
    const query_params = try req.query();
    const body = if (std.mem.eql(u8, query_params.get("variant") orelse "alpha", "omega")) alternate_dynamic_body else dynamic_body;
    const midpoint = body.len / 2;
    try res.chunk(body[0..midpoint]);
    try res.chunk(body[midpoint..]);
    try res.write();
}

fn badRequest(res: *tk.Response, body: []const u8) !void {
    res.status = 400;
    res.content_type = .TEXT;
    res.body = body;
}

const routes: []const tk.Route = &.{
    .get("/health", json),
    .get("/plaintext", text),
    .get("/empty", empty),
    .get("/headers", headers),
    .get("/json", json),
    .post("/echo", echo),
    .get("/does-not-exist", explicitNotFound),
    .get("/route/:id", parameter),
    .get("/wild/*", wildcard),
    .get("/query?", query),
    .get("/render", render),
    .get("/render/dynamic", renderDynamic),
    .get("/render/size/:bytes", renderSized),
    .get("/static", staticPage),
    .get("/stream", stream),
    .get("/stream/dynamic", streamDynamic),
};

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 2) return error.ExpectedPort;
    const port = try std.fmt.parseInt(u16, args[1], 10);
    if (port == 0) return error.InvalidPort;

    var server = try tk.Server.init(init.io, init.gpa, routes, .{
        .listen = .{ .hostname = "127.0.0.1", .port = port },
        .request = .{ .max_body_size = 1024 * 1024, .buffer_size = 16 * 1024 },
        .workers = .{ .count = 8, .max_conn = 256 },
    });
    defer server.deinit();
    try server.start();
}
