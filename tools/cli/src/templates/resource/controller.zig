const std = @import("std");
const w = @import("kokow");
const __TYPE__Service = @import("service.zig").__TYPE__Service;

/// The request body of `POST /__NAME__`.
const CreateDto = struct { name: []const u8 };

pub fn register(app: *w.Application) !void {
    const routes = app.group("/__NAME__", &.{});
    try routes.get("", list);
    try routes.get("/:id", find);
    try routes.post("", create);
}

fn list(ctx: *w.Context) !w.Response {
    const service = ctx.service(__TYPE__Service).?;
    return ctx.json(try service.list(ctx.allocator));
}

fn find(ctx: *w.Context) !w.Response {
    const id = std.fmt.parseInt(u32, ctx.param("id").?, 10) catch
        return fail(ctx, .bad_request, "id must be a number");
    const item = ctx.service(__TYPE__Service).?.find(id) orelse
        return fail(ctx, .not_found, "not found");
    return ctx.json(item);
}

fn create(ctx: *w.Context) !w.Response {
    const dto = ctx.parseJson(CreateDto) catch return fail(ctx, .bad_request, "invalid JSON body");
    defer dto.deinit();
    const item = ctx.service(__TYPE__Service).?.create(dto.value.name) catch |err| return switch (err) {
        error.InvalidName => fail(ctx, .bad_request, "name must be 1 to 64 bytes"),
        error.Full => fail(ctx, .service_unavailable, "storage is full"),
    };
    return (try ctx.json(item)).withStatus(.created);
}

fn fail(ctx: *w.Context, status: w.Status, message: []const u8) !w.Response {
    return (try ctx.json(.{ .@"error" = message })).withStatus(status);
}
