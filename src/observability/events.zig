//! Transport-neutral observability event contract.
const std = @import("std");

pub const Level = enum { debug, info, warn, err };

pub const Event = struct {
    level: Level,
    name: []const u8,
    message: []const u8 = "",
};

pub const Sink = *const fn (Event) void;

pub fn emit(sink: ?Sink, event: Event) void {
    if (sink) |write| write(event);
}

test "observability emits only through the supplied sink" {
    const State = struct {
        seen: bool = false,
        fn record(self: *@This(), _: Event) void {
            self.seen = true;
        }
    };
    var state = State{};
    const Adapter = struct {
        var target: *State = undefined;
        fn record(event: Event) void {
            target.record(event);
        }
    };
    Adapter.target = &state;
    emit(Adapter.record, .{ .level = .info, .name = "started" });
    try std.testing.expect(state.seen);
}
