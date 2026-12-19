const std = @import("std");
const w = @import("kokow");

pub fn limit(raw: ?[]const u8) !usize {
    const value = std.fmt.parseInt(usize, raw orelse "120", 10) catch return error.InvalidWriteRate;
    if (value == 0 or value > 10000) return error.InvalidWriteRate;
    return value;
}

pub fn owner(ctx: *const w.Context) []const u8 {
    return ctx.principal orelse "";
}

pub fn now() u64 {
    const io = std.Io.Threaded.global_single_threaded.io();
    return @intCast(@max(0, std.Io.Clock.awake.now(io).toMilliseconds()));
}

pub fn enforce(ctx: *w.Context, next: w.Next) anyerror!w.Response {
    switch (ctx.request.method) {
        .POST, .PATCH, .DELETE => {
            var response = try w.security.rate_limit.enforce(ctx, next);
            if (response.status == .too_many_requests) {
                response.content_type = "application/json";
                response.body = "{\"error\":{\"code\":\"rate_limited\",\"message\":\"Too many writes\"}}";
            }
            return response;
        },
        else => return next.run(ctx),
    }
}

pub fn idempotencyKey(request: w.Request) ![]const u8 {
    var key: ?[]const u8 = null;
    for (request.headers) |header| {
        if (!std.ascii.eqlIgnoreCase(header.name, "idempotency-key")) continue;
        if (key != null) return error.InvalidIdempotencyKey;
        key = header.value;
    }
    const value = key orelse return error.InvalidIdempotencyKey;
    if (value.len == 0 or value.len > 128) return error.InvalidIdempotencyKey;
    for (value) |ch| {
        if (!std.ascii.isAlphanumeric(ch) and std.mem.findScalar(u8, ".-_~", ch) == null)
            return error.InvalidIdempotencyKey;
    }
    return value;
}

test "idempotency accepts one bounded header and the quota is finite" {
    const valid = try w.Request.init(.POST, "/api/items", &.{.{ .name = "Idempotency-Key", .value = "request-001" }}, "");
    try std.testing.expectEqualStrings("request-001", try idempotencyKey(valid));
    const repeated = try w.Request.init(.POST, "/api/items", &.{
        .{ .name = "idempotency-key", .value = "first" },
        .{ .name = "IDEMPOTENCY-KEY", .value = "second" },
    }, "");
    try std.testing.expectError(error.InvalidIdempotencyKey, idempotencyKey(repeated));
    try std.testing.expectError(error.InvalidWriteRate, limit("0"));
    try std.testing.expectError(error.InvalidWriteRate, limit("10001"));
    try std.testing.expectEqual(@as(usize, 120), try limit(null));
}
