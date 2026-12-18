const w = @import("kokow");
const mapping = @import("mapping");
const handlers = @import("handlers.zig");
const errors = @import("../../http/errors.zig");

const routes = mapping.routes(.{ handlers.health, handlers.list, handlers.create, handlers.get, handlers.update, handlers.delete }, errors.handle);

pub fn register(builder: *w.ApplicationBuilder) !void {
    for (routes) |route| try builder.addRoute(route);
}
