const w = @import("kokow");
const controller = @import("controller.zig");
const Service = @import("service.zig").Service;

pub fn register(app: *w.Application, service: *Service) !void {
    try app.addModule(.{ .name = "health" });
    try app.provide(Service, service);
    try app.get("/health", controller.health);
    try app.get("/ready", controller.ready);
}
