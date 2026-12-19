const std = @import("std");
const w = @import("kokow");

pub fn install(app: *w.Application, guard: *w.security.auth.Guard) !void {
    try app.provide(w.security.auth.Guard, guard);
}

pub fn middleware() w.Middleware {
    return w.security.auth.require;
}

pub fn authenticate(request: w.Request) w.security.auth.Result {
    const value = request.header("authorization") orelse return .missing;
    if (!std.mem.startsWith(u8, value, "Bearer ")) return .invalid;
    const token = value[7..];
    if (token.len == 0) return .invalid;
    return .{ .authenticated = token };
}
