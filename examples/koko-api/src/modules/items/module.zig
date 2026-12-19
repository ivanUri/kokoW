const w = @import("kokow");
const mapping = @import("mapping");
const handlers = @import("handlers.zig");
const errors = @import("../../http/errors.zig");
const writes = @import("../../security/write_policy.zig");

const std = @import("std");

const routes = mapping.routes(.{ handlers.health, handlers.list, handlers.create, handlers.get, handlers.update, handlers.delete }, errors.handle);

pub fn register(builder: *w.ApplicationBuilder) !void {
    for (routes) |route| {
        var scoped = route;
        if (!std.mem.eql(u8, route.pattern, "/health")) scoped.middleware = &.{ requireOwner, writes.enforce };
        try builder.addRoute(scoped);
    }
}

fn requireOwner(ctx: *w.Context, next: w.Next) anyerror!w.Response {
    var response = try w.security.credentials.requireBearer(ctx, next);
    if (response.status == .unauthorized) {
        response.content_type = "application/json";
        response.body = "{\"error\":{\"code\":\"unauthorized\",\"message\":\"Valid bearer required\"}}";
    }
    return response;
}
