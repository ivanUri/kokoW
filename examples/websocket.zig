//! Opt-in loopback demonstration; the token here is a public test fixture,
//! NEVER a deployment credential. Real apps should use security middleware.
const std = @import("std");
const w = @import("kokow");
const ws = @import("ws_adapter");

const SocketState = struct {
    io: std.Io,
    message: [4096]u8 = undefined,
    queue: [8192]u8 = undefined,
    scratch: [8192]u8 = undefined,

    fn run(raw: *anyopaque, input: *std.Io.Reader, output: *std.Io.Writer) !void {
        const self: *SocketState = @ptrCast(@alignCast(raw));
        var session = try ws.Session.init(.client, &self.message, &self.queue, &self.scratch, .{});
        try session.serve(self.io, input, output, raw, echo);
    }

    fn echo(_: *anyopaque, session: *ws.Session, event: ws.Event, now: u64) !void {
        switch (event.opcode) {
            .text, .binary => try session.send(event.opcode, event.payload, null, now),
            else => {},
        }
    }
};

fn health(_: *w.Context) !w.Response {
    return w.Response.text("ok");
}

fn authorize(request: w.Request) w.security.auth.Result {
    const value = request.header("authorization") orelse return .missing;
    return if (std.mem.eql(u8, value, "Bearer websocket-demo-fixture")) .{ .authenticated = "demo" } else .invalid;
}

fn upgrade(ctx: *w.Context) !w.Response {
    const state = try ctx.allocator.create(SocketState);
    state.* = .{ .io = ctx.io orelse return error.IoUnavailable };
    return w.Response.websocket(.{
        .origin = .{ .exact = "https://example.test" },
        .subprotocol = "koko.echo",
        .context = state,
        .run = SocketState.run,
    });
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const port = if (args.len > 1) try std.fmt.parseInt(u16, args[1], 10) else 8082;
    var guard = w.security.auth.Guard{ .authenticate = authorize };
    var registry = w.services.Registry.init(init.gpa);
    defer registry.deinit();
    try registry.provide(w.security.auth.Guard, &guard);
    const routes = [_]w.Route{
        .{ .method = .GET, .pattern = "/health", .handler = health },
        .{ .method = .GET, .pattern = "/socket", .handler = upgrade, .middleware = &.{w.security.auth.require} },
    };
    const app = (try w.App.init(&routes, &.{})).withServices(&registry);
    var controller = w.server.ShutdownController.init(init.io);
    var signals = try w.runtime.signals.ProcessSignals.install(&controller);
    defer signals.deinit();
    try w.server.serveWithShutdown(init.io, init.gpa, .{ .ip4 = .loopback(port) }, app, .{
        .request_timeout_ms = 5000,
        .write_timeout_ms = 5000,
        .shutdown_timeout_ms = 1000,
    }, &controller);
}
