const w = @import("kokow");
const std = @import("std");
const mapping = @import("mapping");
const controller = @import("controller.zig");
const health = @import("../health/controller.zig");
const auth = @import("../../infrastructure/auth/guard.zig");
const errors = @import("../../shared/errors.zig");
const Service = @import("service.zig").Service;

const routes = mapping.routes(.{ health.health, controller.list, controller.create, controller.get, controller.update, controller.delete }, errors.handle);

pub fn register(app: *w.Application, service: *Service) !void {
    try app.addModule(.{ .name = "items" });
    try app.provide(Service, service);
    for (routes) |route| {
        var scoped = route;
        if (!std.mem.eql(u8, route.pattern, "/health")) scoped.middleware = &.{auth.require};
        try app.builder.addRoute(scoped);
        // Keep the original unversioned collection read available.
        if (route.method == .GET and std.mem.eql(u8, route.pattern, "/v1/items")) {
            scoped.pattern = "/items";
            scoped.operation_id = null;
            try app.builder.addRoute(scoped);
        }
    }
}
