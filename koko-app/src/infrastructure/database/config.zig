const std = @import("std");

pub const Config = struct {
    url: ?[]const u8 = null,
    min_connections: usize = 1,
    max_connections: usize = 8,
    connect_timeout_seconds: u16 = 5,
    statement_timeout_ms: u32 = 5000,
    lock_timeout_ms: u32 = 2000,

    pub fn validate(self: Config) !void {
        if (self.min_connections == 0 or self.max_connections == 0 or self.min_connections > self.max_connections) return error.InvalidPoolSize;
        if (self.connect_timeout_seconds == 0) return error.InvalidConnectTimeout;
        if (self.statement_timeout_ms == 0 or self.lock_timeout_ms == 0) return error.InvalidQueryTimeout;
    }

    pub fn enabled(self: Config) bool {
        return self.url != null and self.url.?.len != 0;
    }
};

test "database config validates bounded pool defaults" {
    try (Config{}).validate();
    try std.testing.expectError(error.InvalidPoolSize, (Config{ .min_connections = 2, .max_connections = 1 }).validate());
}
