//! Runtime health/readiness state shared by probes and service managers.
const std = @import("std");
const http = @import("../http/root.zig");

pub const Status = enum(u8) {
    starting,
    ready,
    draining,
    stopped,
    failed,
};

pub const Snapshot = struct {
    status: Status,

    pub fn live(self: Snapshot) bool {
        return self.status != .stopped and self.status != .failed;
    }

    pub fn ready(self: Snapshot) bool {
        return self.status == .ready;
    }
};

/// A small lock-free state machine for liveness/readiness probes. It does not
/// expose application details and is safe to read from a probe thread while
/// the runtime changes lifecycle state.
pub const State = struct {
    status: std.atomic.Value(u8) = .init(@backingInt(Status.starting)),

    pub fn markStarting(self: *State) void {
        self.store(.starting);
    }

    pub fn markReady(self: *State) void {
        self.store(.ready);
    }

    pub fn markDraining(self: *State) void {
        self.store(.draining);
    }

    pub fn markStopped(self: *State) void {
        self.store(.stopped);
    }

    pub fn markFailed(self: *State) void {
        self.store(.failed);
    }

    pub fn snapshot(self: *const State) Snapshot {
        return .{ .status = @fromBackingInt(@intCast(self.status.load(.acquire))) };
    }

    fn store(self: *State, status: Status) void {
        self.status.store(@backingInt(status), .release);
    }
};

pub fn liveness(state: *const State) http.Response {
    return if (state.snapshot().live()) http.Response.text("ok") else http.Response.text("unavailable").withStatus(.service_unavailable);
}

pub fn readiness(state: *const State) http.Response {
    return if (state.snapshot().ready()) http.Response.text("ready") else http.Response.text("not ready").withStatus(.service_unavailable);
}

test "health state exposes live and readiness transitions" {
    var health = State{};
    try std.testing.expect(health.snapshot().live());
    try std.testing.expect(!health.snapshot().ready());
    health.markReady();
    try std.testing.expect(health.snapshot().ready());
    health.markDraining();
    try std.testing.expect(health.snapshot().live());
    health.markStopped();
    try std.testing.expect(!health.snapshot().live());
    health.markFailed();
    try std.testing.expect(!health.snapshot().live());
    try std.testing.expectEqual(http.Status.service_unavailable, liveness(&health).status);
    try std.testing.expectEqual(http.Status.service_unavailable, readiness(&health).status);
}
