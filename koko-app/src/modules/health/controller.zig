const std = @import("std");
const w = @import("kokow");
const Service = @import("service.zig").Service;

pub fn health(ctx: *w.Context) !w.Response {
    const service = ctx.service(Service) orelse return error.HealthServiceUnavailable;
    return w.Response.json(ctx.allocator, service.check());
}

pub fn ready(ctx: *w.Context) !w.Response {
    const service = ctx.service(Service) orelse return w.Response.text("not ready").withStatus(.service_unavailable);
    if (std.mem.eql(u8, service.check().status, "ok")) return w.Response.text("ready");
    return w.Response.text("not ready").withStatus(.service_unavailable);
}
