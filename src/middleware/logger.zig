//! One line per request: method, path, status and duration.
const std = @import("std");
const http = @import("../http/root.zig");
const context = @import("context.zig");
const chain = @import("chain.zig");

const log = std.log.scoped(.http);

/// Logs the path without the query string, which often carries secrets.
pub fn middleware(ctx: *context.Context, next: chain.Next) anyerror!http.Response {
    const started = if (ctx.io) |io| std.Io.Timestamp.now(io, .awake) else null;
    const response = next.run(ctx) catch |err| {
        log.info("{s} {f} error.{s} {d}us", .{ @tagName(ctx.request.method), std.ascii.hexEscape(ctx.request.path, .lower), @errorName(err), elapsed(ctx, started) });
        return err;
    };
    log.info("{s} {f} {d} {d}us", .{ @tagName(ctx.request.method), std.ascii.hexEscape(ctx.request.path, .lower), @backingInt(response.status), elapsed(ctx, started) });
    return response;
}

fn elapsed(ctx: *const context.Context, started: ?std.Io.Timestamp) i64 {
    const io = ctx.io orelse return 0;
    return @intCast(@divTrunc((started orelse return 0).durationTo(std.Io.Timestamp.now(io, .awake)).nanoseconds, std.time.ns_per_us));
}
