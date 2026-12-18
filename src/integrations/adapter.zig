//! Optional integration descriptor. Core never imports concrete integrations.
const std = @import("std");

pub const Adapter = struct {
    name: []const u8,
    start: *const fn () anyerror!void,
    stop: *const fn () anyerror!void,

    pub fn validate(self: Adapter) !void {
        if (self.name.len == 0) return error.InvalidAdapterName;
    }
};

test "integration adapters expose explicit lifecycle hooks" {
    const noop = struct {
        fn start() !void {}
        fn stop() !void {}
    };
    const adapter = Adapter{ .name = "example", .start = noop.start, .stop = noop.stop };
    try adapter.validate();
    try adapter.start();
    try adapter.stop();
    try std.testing.expect(true);
}
