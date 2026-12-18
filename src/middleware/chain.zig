//! Ordered middleware and handler continuation contract.
const http = @import("../http/root.zig");
const context = @import("context.zig");

pub const Handler = *const fn (*context.Context) anyerror!http.Response;
pub const Middleware = *const fn (*context.Context, Next) anyerror!http.Response;

pub const Next = struct {
    middleware: []const Middleware,
    route_middleware: []const Middleware = &.{},
    handler: Handler,

    /// Each continuation consumes at most one middleware entry.
    pub fn run(self: Next, ctx: *context.Context) anyerror!http.Response {
        if (self.middleware.len != 0) return self.middleware[0](ctx, .{
            .middleware = self.middleware[1..],
            .route_middleware = self.route_middleware,
            .handler = self.handler,
        });
        if (self.route_middleware.len != 0) return self.route_middleware[0](ctx, .{
            .middleware = &.{},
            .route_middleware = self.route_middleware[1..],
            .handler = self.handler,
        });
        return self.handler(ctx);
    }
};

test "middleware continuation short-circuits in deterministic order" {
    const handler = struct {
        fn run(_: *context.Context) !http.Response {
            return http.Response.text("handler");
        }
    }.run;
    const first = struct {
        fn run(_: *context.Context, _: Next) !http.Response {
            return http.Response.text("short");
        }
    }.run;
    var ctx: context.Context = undefined;
    const response = try (Next{ .middleware = &.{first}, .handler = handler }).run(&ctx);
    try @import("std").testing.expectEqualStrings("short", response.body);
}
