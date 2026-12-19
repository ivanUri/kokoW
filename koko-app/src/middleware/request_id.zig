const w = @import("kokow");

pub fn handler(ctx: *w.Context, next: w.Next) !w.Response {
    ctx.request_id = ctx.request.header("x-request-id") orelse "local-request";
    // The runtime owns the reserved x-request-id response header. Middleware
    // only enriches the request context and never emits a duplicate header.
    return next.run(ctx);
}
