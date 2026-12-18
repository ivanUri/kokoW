//! Deterministic application startup and shutdown hooks.
const std = @import("std");

pub const State = enum {
    configuring,
    ready,
    running,
    draining,
    stopped,
};

pub const Hook = struct {
    name: []const u8,
    context: *anyopaque,
    start: ?*const fn (*anyopaque) anyerror!void = null,
    stop: ?*const fn (*anyopaque) anyerror!void = null,
};

pub const Lifecycle = struct {
    allocator: std.mem.Allocator,
    hooks: std.ArrayList(Hook) = .empty,
    state: State = .configuring,

    pub fn init(allocator: std.mem.Allocator) Lifecycle {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Lifecycle) void {
        self.hooks.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn add(self: *Lifecycle, hook: Hook) !void {
        if (self.state != .configuring) return error.LifecycleFrozen;
        if (hook.name.len == 0) return error.InvalidLifecycleHook;
        for (self.hooks.items) |existing| {
            if (std.mem.eql(u8, existing.name, hook.name)) return error.DuplicateLifecycleHook;
        }
        try self.hooks.append(self.allocator, hook);
    }

    pub fn markReady(self: *Lifecycle) !void {
        if (self.state != .configuring) return error.InvalidLifecycleTransition;
        self.state = .ready;
    }

    pub fn start(self: *Lifecycle) !void {
        if (self.state != .ready) return error.InvalidLifecycleTransition;
        var started: usize = 0;
        while (started < self.hooks.items.len) : (started += 1) {
            if (self.hooks.items[started].start) |start_fn| {
                start_fn(self.hooks.items[started].context) catch |err| {
                    var index = started;
                    while (index > 0) {
                        index -= 1;
                        if (self.hooks.items[index].stop) |stop_fn| stop_fn(self.hooks.items[index].context) catch {};
                    }
                    return err;
                };
            }
        }
        self.state = .running;
    }

    pub fn shutdown(self: *Lifecycle) !void {
        if (self.state == .stopped) return;
        if (self.state != .running and self.state != .ready) return error.InvalidLifecycleTransition;
        self.state = .draining;
        var index = self.hooks.items.len;
        while (index > 0) {
            index -= 1;
            if (self.hooks.items[index].stop) |stop_fn| try stop_fn(self.hooks.items[index].context);
        }
        self.state = .stopped;
    }
};

test "lifecycle starts in order and stops in reverse order" {
    const StateData = struct { events: *std.ArrayList(u8), value: u8 };
    const Hooks = struct {
        fn start(ctx: *anyopaque) !void {
            const data: *StateData = @ptrCast(@alignCast(ctx));
            try data.events.append(std.testing.allocator, data.value);
        }
        fn stop(ctx: *anyopaque) !void {
            const data: *StateData = @ptrCast(@alignCast(ctx));
            try data.events.append(std.testing.allocator, data.value + 10);
        }
    };
    var events: std.ArrayList(u8) = .empty;
    defer events.deinit(std.testing.allocator);
    var first = StateData{ .events = &events, .value = 1 };
    var second = StateData{ .events = &events, .value = 2 };
    var lifecycle = Lifecycle.init(std.testing.allocator);
    defer lifecycle.deinit();
    try lifecycle.add(.{ .name = "first", .context = &first, .start = Hooks.start, .stop = Hooks.stop });
    try lifecycle.add(.{ .name = "second", .context = &second, .start = Hooks.start, .stop = Hooks.stop });
    try lifecycle.markReady();
    try lifecycle.start();
    try lifecycle.shutdown();
    try std.testing.expectEqualSlices(u8, &.{ 1, 2, 12, 11 }, events.items);
}
