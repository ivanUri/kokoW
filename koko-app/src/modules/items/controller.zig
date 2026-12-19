const w = @import("kokow");
const Service = @import("service.zig").Service;

pub fn notImplemented(ctx: *w.Context) !w.Response {
    _ = ctx.service(Service) orelse return error.ItemsServiceUnavailable;
    return w.Response.text("items module is reserved for the PostgreSQL CRUD phase").withStatus(.not_implemented);
}
