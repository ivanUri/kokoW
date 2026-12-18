const w = @import("kokow");
const handlers = @import("handlers.zig");

const routes = [_]w.Route{
    .{ .method = .GET, .pattern = "/bench/plain", .handler = handlers.plain, .operation_id = "bench.plain" },
    .{ .method = .GET, .pattern = "/bench/json", .handler = handlers.json, .operation_id = "bench.json" },
    .{ .method = .GET, .pattern = "/bench/info", .handler = handlers.info, .operation_id = "bench.info" },
    .{ .method = .GET, .pattern = "/bench/cpu/:rounds", .handler = handlers.cpu, .operation_id = "bench.cpu" },
    .{ .method = .GET, .pattern = "/bench/bulk/:count", .handler = handlers.bulk, .operation_id = "bench.bulk" },
    .{ .method = .GET, .pattern = "/bench/database", .handler = handlers.database, .operation_id = "bench.database" },
};

pub fn register(builder: *w.ApplicationBuilder) !void {
    for (routes) |route| try builder.addRoute(route);
}
