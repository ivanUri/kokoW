const w = @import("kokow");
const handlers = @import("handlers.zig");

const routes = [_]w.Route{
    .{ .method = .GET, .pattern = "/health", .handler = handlers.health, .operation_id = "health" },
    .{ .method = .GET, .pattern = "/api/items", .handler = handlers.list, .operation_id = "items.list" },
    .{ .method = .POST, .pattern = "/api/items", .handler = handlers.create, .operation_id = "items.create" },
    .{ .method = .GET, .pattern = "/api/items/:id", .handler = handlers.get, .operation_id = "items.get" },
    .{ .method = .DELETE, .pattern = "/api/items/:id", .handler = handlers.delete, .operation_id = "items.delete" },
};

pub fn register(builder: *w.ApplicationBuilder) !void {
    for (routes) |route| try builder.addRoute(route);
}
