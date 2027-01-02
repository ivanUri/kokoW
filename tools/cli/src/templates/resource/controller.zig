const std = @import("std");
const w = @import("kokow");
const __TYPE__Service = @import("service.zig").__TYPE__Service;

/// The request body of `POST /__NAME__`. `rules` are checked before the handler
/// sees the value, and they appear in the generated API document.
const CreateDto = struct {
    name: []const u8,

    pub const rules = .{ .name = .{ .min_len = 1, .max_len = 64 } };
};

pub fn register(app: *w.Application) !void {
    const routes = app.group("/__NAME__", &.{});
    try routes.get("", list);
    try routes.get("/:id", find);
    try routes.describe(.POST, "", create, .{ .summary = "Create in __NAME__", .body = CreateDto, .status = .created });
}

fn list(ctx: *w.Context) !w.Response {
    const service = ctx.service(__TYPE__Service).?;
    return ctx.json(try service.list(ctx.allocator));
}

// A returned error becomes a JSON response: `error.NotFound` is a 404, and a
// bad parameter or body from `paramAs` and `body` is a 400.
fn find(ctx: *w.Context) !w.Response {
    const id = try ctx.paramAs(u32, "id");
    const item = ctx.service(__TYPE__Service).?.find(id) orelse return error.NotFound;
    return ctx.json(item);
}

fn create(ctx: *w.Context) !w.Response {
    const dto = try ctx.body(CreateDto);
    const item = ctx.service(__TYPE__Service).?.create(dto.name) catch |err| return switch (err) {
        error.InvalidName => error.BadRequest,
        error.Full => error.ServiceUnavailable,
    };
    return (try ctx.json(item)).withStatus(.created);
}
