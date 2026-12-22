//! Standalone zzz application for the KokoW Performance Lab.
const std = @import("std");
const zzz = @import("zzz");
const http = zzz.http;
const Secsock = zzz.Secsock;
const tardy = zzz.tardy;
const Route = http.Router.Route;

const template_body = "<main><h1>KokoW</h1><p>benchmark</p></main>";
const dynamic_body = "<main><h1>Koko &lt;performance&gt;</h1><p>A &amp; B</p><ul><li>&lt;alpha&gt;</li><li>βeta &amp; gamma</li></ul><footer>ok</footer></main>";
const alternate_dynamic_body = "<main><h1>Koko Ω</h1><p>C &lt; D</p><ul><li>ωmega &amp; delta</li></ul></main>";
const static_body = "<!doctype html><title>KokoW static</title>";

fn response(ctx: *const http.Context, status: http.Status, mime: http.Mime, body: []const u8) !http.Respond {
    return ctx.response.apply(.{ .status = status, .mime = mime, .body = body });
}

fn text(ctx: *const http.Context, _: void) !http.Respond {
    return response(ctx, .OK, .TEXT, "hello from kokow");
}
fn empty(ctx: *const http.Context, _: void) !http.Respond {
    return response(ctx, .OK, .TEXT, "");
}
fn headers(ctx: *const http.Context, _: void) !http.Respond {
    try ctx.response.headers.put(ctx.arena, "x-kokow-perf", "present");
    return response(ctx, .OK, .TEXT, "headers-ok");
}
fn json(ctx: *const http.Context, _: void) !http.Respond {
    return response(ctx, .OK, .JSON, "{\"status\":\"ok\"}");
}
fn echo(ctx: *const http.Context, _: void) !http.Respond {
    const input = ctx.request.body orelse "";
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(input, &digest, .{});
    const hex = std.fmt.bytesToHex(digest, .lower);
    const body = try ctx.arena.print("{{\"size\":{d},\"sha256\":\"{s}\"}}", .{ input.len, &hex });
    return response(ctx, .OK, .JSON, body);
}
fn parameter(ctx: *const http.Context, _: void) !http.Respond {
    const prefix = "/route/";
    const path = ctx.request.uri orelse "";
    return response(ctx, .OK, .TEXT, if (std.mem.startsWith(u8, path, prefix)) path[prefix.len..] else "missing");
}
fn wildcard(ctx: *const http.Context, _: void) !http.Respond {
    const prefix = "/wild/";
    const path = ctx.request.uri orelse "";
    return response(ctx, .OK, .TEXT, if (std.mem.startsWith(u8, path, prefix)) path[prefix.len..] else "missing");
}
fn query(ctx: *const http.Context, _: void) !http.Respond {
    return response(ctx, .OK, .TEXT, @constCast(ctx.queries).get("value") orelse "missing");
}
fn render(ctx: *const http.Context, _: void) !http.Respond {
    return response(ctx, .OK, .HTML, template_body);
}
fn renderDynamic(ctx: *const http.Context, _: void) !http.Respond {
    return response(ctx, .OK, .HTML, if (std.mem.eql(u8, @constCast(ctx.queries).get("variant") orelse "alpha", "omega")) alternate_dynamic_body else dynamic_body);
}
fn staticPage(ctx: *const http.Context, _: void) !http.Respond {
    return response(ctx, .OK, .HTML, static_body);
}
fn stream(ctx: *const http.Context, _: void) !http.Respond {
    return response(ctx, .OK, .HTML, template_body);
}
fn streamDynamic(ctx: *const http.Context, _: void) !http.Respond {
    return response(ctx, .OK, .HTML, if (std.mem.eql(u8, @constCast(ctx.queries).get("variant") orelse "alpha", "omega")) alternate_dynamic_body else dynamic_body);
}
fn sized(ctx: *const http.Context, _: void) !http.Respond {
    const prefix = "/render/size/";
    const path = ctx.request.uri orelse "";
    const raw = if (std.mem.startsWith(u8, path, prefix)) path[prefix.len..] else return response(ctx, .@"Bad Request", .TEXT, "missing size");
    const size = std.fmt.parseInt(usize, raw, 10) catch return response(ctx, .@"Bad Request", .TEXT, "invalid size");
    if (size == 0 or size > 1024 * 1024) return response(ctx, .@"Bad Request", .TEXT, "size out of range");
    const body = try ctx.arena.alloc(u8, size);
    @memset(body, 'x');
    return response(ctx, .OK, .HTML, body);
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 2) return error.ExpectedPort;
    const port = try std.fmt.parseInt(u16, args[1], 10);
    if (port == 0) return error.InvalidPort;

    const tcp = try Secsock.Unsecured.empty.tcp(init.gpa, .{ .host = "127.0.0.1", .port = port });
    defer tcp.deinit(init.gpa);
    var router: http.Router = try .init(init.gpa, &.{
        Route.init("/health").get({}, json).layer(),
        Route.init("/plaintext").get({}, text).layer(),
        Route.init("/empty").get({}, empty).layer(),
        Route.init("/headers").get({}, headers).layer(),
        Route.init("/json").get({}, json).layer(),
        Route.init("/echo").post({}, echo).layer(),
        Route.init("/route/*").get({}, parameter).layer(),
        Route.init("/wild/*").get({}, wildcard).layer(),
        Route.init("/query").get({}, query).layer(),
        Route.init("/render").get({}, render).layer(),
        Route.init("/render/dynamic").get({}, renderDynamic).layer(),
        Route.init("/render/size/*").get({}, sized).layer(),
        Route.init("/static").get({}, staticPage).layer(),
        Route.init("/stream").get({}, stream).layer(),
        Route.init("/stream/dynamic").get({}, streamDynamic).layer(),
    }, .{});
    defer router.deinit(init.gpa);

    const EntryParams = struct { router: *const http.Router, tls: *const Secsock };
    const run_params: EntryParams = .{ .router = &router, .tls = &tcp };
    var runtime: tardy.Tardy(.auto) = try .init(init.gpa, init.io, .{ .threading = .auto });
    defer runtime.deinit();
    try runtime.entry(run_params, struct {
        fn start(rt: *tardy.Runtime, entry_params: EntryParams) !void {
            var server: http.Server = .init(.{ .keepalive_count_max = null, .connection_count_max = 256 });
            try server.serve(rt, entry_params.router, entry_params.tls);
        }
    }.start);
}
