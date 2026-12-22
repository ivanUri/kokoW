//! Standalone http.zig application for the KokoW Performance Lab.
const std = @import("std");
const httpz = @import("httpz");

const template_body = "<main><h1>KokoW</h1><p>benchmark</p></main>";
const dynamic_body = "<main><h1>Koko &lt;performance&gt;</h1><p>A &amp; B</p><ul><li>&lt;alpha&gt;</li><li>βeta &amp; gamma</li></ul><footer>ok</footer></main>";
const alternate_dynamic_body = "<main><h1>Koko Ω</h1><p>C &lt; D</p><ul><li>ωmega &amp; delta</li></ul></main>";
const static_body = "<!doctype html><title>KokoW static</title>";

fn text(_: *httpz.Request, res: *httpz.Response) !void {
    res.content_type = .TEXT;
    res.body = "hello from kokow";
}

fn empty(_: *httpz.Request, res: *httpz.Response) !void {
    res.content_type = .TEXT;
    res.body = "";
}

fn headers(_: *httpz.Request, res: *httpz.Response) !void {
    res.content_type = .TEXT;
    res.header("x-kokow-perf", "present");
    res.body = "headers-ok";
}

fn json(_: *httpz.Request, res: *httpz.Response) !void {
    try res.json(.{ .status = "ok" }, .{});
}

fn echo(req: *httpz.Request, res: *httpz.Response) !void {
    const body = req.body() orelse "";
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(body, &digest, .{});
    const hex = std.fmt.bytesToHex(digest, .lower);
    try res.json(.{ .size = body.len, .sha256 = &hex }, .{});
}

fn parameter(req: *httpz.Request, res: *httpz.Response) !void {
    res.content_type = .TEXT;
    res.body = req.param("id") orelse "missing";
}

fn wildcard(req: *httpz.Request, res: *httpz.Response) !void {
    res.content_type = .TEXT;
    const prefix = "/wild/";
    res.body = if (std.mem.startsWith(u8, req.url.path, prefix)) req.url.path[prefix.len..] else "missing";
}

fn query(req: *httpz.Request, res: *httpz.Response) !void {
    res.content_type = .TEXT;
    res.body = (try req.query()).get("value") orelse "missing";
}

fn render(_: *httpz.Request, res: *httpz.Response) !void {
    res.content_type = .HTML;
    res.body = template_body;
}

fn renderDynamic(req: *httpz.Request, res: *httpz.Response) !void {
    res.content_type = .HTML;
    const query_params = try req.query();
    res.body = if (std.mem.eql(u8, query_params.get("variant") orelse "alpha", "omega")) alternate_dynamic_body else dynamic_body;
}

fn renderSized(req: *httpz.Request, res: *httpz.Response) !void {
    const raw_size = req.param("bytes") orelse return badRequest(res, "missing size");
    const size = std.fmt.parseInt(usize, raw_size, 10) catch return badRequest(res, "invalid size");
    if (size == 0 or size > 1024 * 1024) return badRequest(res, "size out of range");
    const body = try res.arena.alloc(u8, size);
    @memset(body, 'x');
    res.content_type = .HTML;
    res.body = body;
}

fn staticPage(_: *httpz.Request, res: *httpz.Response) !void {
    res.content_type = .HTML;
    res.body = static_body;
}

fn explicitNotFound(_: *httpz.Request, res: *httpz.Response) !void {
    res.status = 404;
    res.content_type = .TEXT;
    res.body = "Not found";
}

fn stream(_: *httpz.Request, res: *httpz.Response) !void {
    res.content_type = .HTML;
    const midpoint = template_body.len / 2;
    try res.chunk(template_body[0..midpoint]);
    try res.chunk(template_body[midpoint..]);
    try res.write();
}

fn streamDynamic(req: *httpz.Request, res: *httpz.Response) !void {
    res.content_type = .HTML;
    const query_params = try req.query();
    const body = if (std.mem.eql(u8, query_params.get("variant") orelse "alpha", "omega")) alternate_dynamic_body else dynamic_body;
    const midpoint = body.len / 2;
    try res.chunk(body[0..midpoint]);
    try res.chunk(body[midpoint..]);
    try res.write();
}

fn badRequest(res: *httpz.Response, body: []const u8) !void {
    res.status = 400;
    res.content_type = .TEXT;
    res.body = body;
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 2) return error.ExpectedPort;
    const port = try std.fmt.parseInt(u16, args[1], 10);
    if (port == 0) return error.InvalidPort;

    var server = try httpz.Server(void).init(init.io, init.gpa, .{
        .address = .{ .ip = .{ .ip4 = try .parse("127.0.0.1", port) } },
        .workers = .{ .count = 8, .max_conn = 256 },
        .request = .{ .max_body_size = 1024 * 1024, .buffer_size = 16 * 1024 },
    }, {});
    defer server.deinit();
    defer server.stop();

    var router = try server.router(.{});
    router.get("/health", json, .{});
    router.get("/plaintext", text, .{});
    router.get("/empty", empty, .{});
    router.get("/headers", headers, .{});
    router.get("/json", json, .{});
    router.post("/echo", echo, .{});
    router.get("/does-not-exist", explicitNotFound, .{});
    router.get("/route/:id", parameter, .{});
    router.get("/wild/*", wildcard, .{});
    router.get("/query", query, .{});
    router.get("/render", render, .{});
    router.get("/render/dynamic", renderDynamic, .{});
    router.get("/render/size/:bytes", renderSized, .{});
    router.get("/static", staticPage, .{});
    router.get("/stream", stream, .{});
    router.get("/stream/dynamic", streamDynamic, .{});
    try server.listen();
}
