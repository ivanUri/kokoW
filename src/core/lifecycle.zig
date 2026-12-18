//! Deterministic application startup, rollback and shutdown hooks.
const std = @import("std");

pub const State = enum {
    configuring,
    ready,
    starting,
    running,
    draining,
    stopped,
    failed,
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
    started: ?[]u8 = null,
    state: State = .configuring,
    cleanup_failures: usize = 0,
    last_error: ?anyerror = null,
    deinitialized: bool = false,

    pub fn init(allocator: std.mem.Allocator) Lifecycle {
        return .{ .allocator = allocator };
    }

    /// Deinit is allowed before startup, after a successful shutdown, or after
    /// a failed startup whose rollback released every active hook. It refuses
    /// to free hook storage while a resource may still be running.
    pub fn deinit(self: *Lifecycle) !void {
        if (self.deinitialized) return;
        if (self.activeCount() != 0 or self.state == .starting or self.state == .running or self.state == .draining)
            return error.LifecycleNotStopped;
        if (self.started) |started| self.allocator.free(started);
        self.hooks.deinit(self.allocator);
        self.deinitialized = true;
    }

    pub fn add(self: *Lifecycle, hook: Hook) !void {
        if (self.deinitialized) return error.LifecycleDeinitialized;
        if (self.state != .configuring) return error.LifecycleFrozen;
        if (hook.name.len == 0) return error.InvalidLifecycleHook;
        for (self.hooks.items) |existing| {
            if (std.mem.eql(u8, existing.name, hook.name)) return error.DuplicateLifecycleHook;
        }
        try self.hooks.append(self.allocator, hook);
    }

    pub fn markReady(self: *Lifecycle) !void {
        if (self.deinitialized) return error.LifecycleDeinitialized;
        if (self.state != .configuring) return error.InvalidLifecycleTransition;
        const started = try self.allocator.alloc(u8, self.hooks.items.len);
        @memset(started, 0);
        self.started = started;
        self.state = .ready;
    }

    fn activeCount(self: *const Lifecycle) usize {
        const started = self.started orelse return 0;
        var count: usize = 0;
        for (started) |active| count += @intFromBool(active != 0);
        return count;
    }

    fn rememberCleanupError(self: *Lifecycle, err: anyerror) void {
        self.cleanup_failures += 1;
        if (self.last_error == null) self.last_error = err;
    }

    fn stopActive(self: *Lifecycle) void {
        const started = self.started orelse return;
        var index = started.len;
        while (index > 0) {
            index -= 1;
            if (started[index] == 0) continue;
            if (self.hooks.items[index].stop) |stop_fn| {
                stop_fn(self.hooks.items[index].context) catch |err| {
                    self.rememberCleanupError(err);
                    continue;
                };
            }
            started[index] = 0;
        }
    }

    pub fn start(self: *Lifecycle) !void {
        if (self.deinitialized) return error.LifecycleDeinitialized;
        if (self.state != .ready) return error.InvalidLifecycleTransition;
        const started = self.started orelse return error.InvalidLifecycleTransition;
        self.state = .starting;
        for (self.hooks.items, 0..) |hook, index| {
            if (hook.start) |start_fn| {
                start_fn(hook.context) catch |err| {
                    self.last_error = err;
                    self.state = .failed;
                    self.stopActive();
                    return err;
                };
            }
            started[index] = 1;
        }
        self.state = .running;
    }

    /// Shutdown is idempotent after the first completed drain. Stop hooks are
    /// all attempted in reverse order; a failure is reported after cleanup
    /// continues. A failed stop remains active and can be retried.
    pub fn shutdown(self: *Lifecycle) !void {
        if (self.deinitialized) return error.LifecycleDeinitialized;
        if (self.state == .stopped) return;
        if (self.state == .ready) {
            self.state = .stopped;
            return;
        }
        if (self.state != .running and self.state != .failed) return error.InvalidLifecycleTransition;
        self.state = .draining;
        const failures_before = self.cleanup_failures;
        self.stopActive();
        if (self.activeCount() != 0) {
            self.state = .failed;
        } else {
            self.state = .stopped;
        }
        if (self.cleanup_failures != failures_before) return error.LifecycleCleanupFailed;
    }

    pub fn lastError(self: *const Lifecycle) ?anyerror {
        return self.last_error;
    }
};

const TestData = struct {
    events: *std.ArrayList(u8),
    value: u8,
    fail_stop: bool = false,
};

const TestHooks = struct {
    fn start(ctx: *anyopaque) !void {
        const data: *TestData = @ptrCast(@alignCast(ctx));
        try data.events.append(std.testing.allocator, data.value);
    }
    fn stop(ctx: *anyopaque) !void {
        const data: *TestData = @ptrCast(@alignCast(ctx));
        try data.events.append(std.testing.allocator, data.value + 10);
        if (data.fail_stop) return error.StopFailed;
    }
};

test "lifecycle starts in order and stops in reverse order" {
    var events: std.ArrayList(u8) = .empty;
    defer events.deinit(std.testing.allocator);
    var first = TestData{ .events = &events, .value = 1 };
    var second = TestData{ .events = &events, .value = 2 };
    var lifecycle = Lifecycle.init(std.testing.allocator);
    try lifecycle.add(.{ .name = "first", .context = &first, .start = TestHooks.start, .stop = TestHooks.stop });
    try lifecycle.add(.{ .name = "second", .context = &second, .start = TestHooks.start, .stop = TestHooks.stop });
    try lifecycle.markReady();
    try lifecycle.start();
    try lifecycle.shutdown();
    try std.testing.expectEqual(State.stopped, lifecycle.state);
    try std.testing.expectEqualSlices(u8, &.{ 1, 2, 12, 11 }, events.items);
    try lifecycle.deinit();
}

test "startup failure rolls back started hooks and records stop failures" {
    var events: std.ArrayList(u8) = .empty;
    defer events.deinit(std.testing.allocator);
    var first = TestData{ .events = &events, .value = 1, .fail_stop = true };
    const failing = struct {
        fn start(_: *anyopaque) !void {
            return error.StartFailed;
        }
    }.start;
    var lifecycle = Lifecycle.init(std.testing.allocator);
    try lifecycle.add(.{ .name = "first", .context = &first, .start = TestHooks.start, .stop = TestHooks.stop });
    try lifecycle.add(.{ .name = "second", .context = &first, .start = failing, .stop = TestHooks.stop });
    try lifecycle.markReady();
    try std.testing.expectError(error.StartFailed, lifecycle.start());
    try std.testing.expectEqual(State.failed, lifecycle.state);
    try std.testing.expectEqual(@as(usize, 1), lifecycle.cleanup_failures);
    try std.testing.expectError(error.LifecycleCleanupFailed, lifecycle.shutdown());
    try std.testing.expectEqual(State.failed, lifecycle.state);
    first.fail_stop = false;
    try lifecycle.shutdown();
    try std.testing.expectEqual(State.stopped, lifecycle.state);
    try lifecycle.deinit();
}

test "deinit refuses active resources and shutdown is idempotent" {
    var events: std.ArrayList(u8) = .empty;
    defer events.deinit(std.testing.allocator);
    var data = TestData{ .events = &events, .value = 1 };
    var lifecycle = Lifecycle.init(std.testing.allocator);
    try lifecycle.add(.{ .name = "one", .context = &data, .start = TestHooks.start, .stop = TestHooks.stop });
    try lifecycle.markReady();
    try lifecycle.start();
    try std.testing.expectError(error.LifecycleNotStopped, lifecycle.deinit());
    try lifecycle.shutdown();
    try lifecycle.shutdown();
    try lifecycle.deinit();
}
