const w = @import("kokow");

pub fn hello(ctx: *w.Context) !w.Response {
    return w.Response.json(ctx.allocator, .{ .message = "hello from KokoW" });
}

pub fn echo(ctx: *w.Context) !w.Response {
    const input = ctx.request.parseJson(ctx.allocator, struct { message: []const u8 }) catch
        return w.Response.text("invalid JSON").withStatus(.bad_request);
    defer input.deinit();
    return w.Response.json(ctx.allocator, input.value);
}
