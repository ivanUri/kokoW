const w = @import("kokow");
const controller = @import("controller.zig");
const Service = @import("service.zig").Service;

pub fn register(app: *w.Application, service: *Service) !void {
    try app.addModule(.{ .name = "greeting" });
    try app.provide(Service, service);
    try app.get("/hello", controller.hello);
    try app.post("/echo", controller.echo);
}
