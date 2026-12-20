const std = @import("std");
const w = @import("kokow");

const credentials = w.security.credentials;

pub const Policy = struct {
    entries: [1]credentials.Entry = undefined,
    store: credentials.Store = undefined,
    policy: credentials.Policy = undefined,

    pub fn install(self: *Policy, app: *w.Application, token: ?[]const u8) !void {
        self.store = try credentials.Store.init(&self.entries);
        if (token) |value| try self.store.registerBearer(value, "operator", now(), std.time.ms_per_day);
        self.policy = .{ .store = &self.store, .kind = .bearer, .now_ms = now };
        try app.provide(credentials.Policy, &self.policy);
    }

    fn now() u64 {
        return @intCast(@max(0, std.Io.Clock.awake.now(std.Io.Threaded.global_single_threaded.io()).toMilliseconds()));
    }
};

pub fn require(ctx: *w.Context, next: w.Next) anyerror!w.Response {
    var response = try credentials.requireBearer(ctx, next);
    if (response.status == .unauthorized) {
        response.content_type = "application/json";
        response.body = "{\"error\":{\"code\":\"unauthorized\",\"message\":\"Valid bearer required\"}}";
    }
    return response;
}
