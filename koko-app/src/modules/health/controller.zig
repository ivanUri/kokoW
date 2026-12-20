const w = @import("kokow");
const contract = @import("contract");
const Service = @import("service.zig").Service;

pub fn health(ctx: *w.Context, _: contract.HealthInput) !contract.HealthOutput {
    const service = ctx.service(Service) orelse return error.HealthServiceUnavailable;
    return service.check();
}

pub fn ready(ctx: *w.Context) !w.Response {
    const service = ctx.service(Service) orelse return w.Response.text("not ready").withStatus(.service_unavailable);
    if (service.repository.ready(ctx)) return w.Response.text("ready");
    return w.Response.text("not ready").withStatus(.service_unavailable);
}
