const w = @import("kokow");
const errors = @import("../../shared/errors.zig");
const dto = @import("dto.zig");
const Service = @import("service.zig").Service;

pub fn hello(ctx: *w.Context) !w.Response {
    return w.Response.json(ctx.allocator, .{ .message = "hello from KokoW" });
}

pub fn echo(ctx: *w.Context) !w.Response {
    const service = ctx.service(Service) orelse return error.GreetingServiceUnavailable;
    const parsed = w.contract.http.parseJson(ctx.allocator, dto.EchoRequest, ctx.request.body, &.{.{ .name = "message", .required = true }}) catch |err|
        return errors.response(ctx.allocator, err);
    defer parsed.deinit();
    if (parsed.value.message.len == 0 or parsed.value.message.len > 4096) return errors.response(ctx.allocator, error.InvalidField);
    return w.Response.json(ctx.allocator, service.echo(parsed.value));
}
