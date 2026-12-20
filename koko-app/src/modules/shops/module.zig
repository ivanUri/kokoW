const w = @import("kokow");
const std = @import("std");
const mapping = @import("watch_mapping");
const controller = @import("controller.zig");
const errors = @import("../../shared/errors.zig");
const auth = @import("../../infrastructure/auth/guard.zig");
const Repository = @import("repository.zig").Repository;
const Service = @import("service.zig").Service;

pub fn register(app: *w.Application, repository: *Repository, service: *Service) !void {
    try app.addModule(.{ .name = "shops" });
    try app.provide(Repository, repository);
    try app.provide(Service, service);
    const routes = [_]w.Route{
        mapping.route_registerShop(controller.register, errors.handle),
        mapping.route_listShops(controller.list, errors.handle),
    };
    for (routes) |route| {
        var scoped = route;
        scoped.middleware = &.{auth.require};
        try app.builder.addRoute(scoped);
    }
}
