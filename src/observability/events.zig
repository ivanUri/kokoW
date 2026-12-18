//! Transport-neutral observability event contract.
const std = @import("std");

pub const Level = enum { debug, info, warn, err };

pub const Event = struct {
    level: Level,
    name: []const u8,
    message: []const u8 = "",
};

pub const Sink = *const fn (Event) void;

/// Request metadata intentionally contains only the normalized path. Query
/// strings, headers and bodies are excluded so an application sink cannot
/// accidentally receive common credential-bearing request material.
pub const RequestRecord = struct {
    request_id: []const u8,
    method: []const u8,
    path: []const u8,
    status: u16,
    duration_ns: u64,
};

pub const RequestSink = *const fn (RequestRecord) void;

pub const MetricsSnapshot = struct {
    requests: u64,
    status_2xx: u64,
    status_3xx: u64,
    status_4xx: u64,
    status_5xx: u64,
    total_duration_ns: u64,
};

/// Lock-free counters suitable for process-local request instrumentation.
/// Exporters remain application-owned; counters never retain request data.
pub const Metrics = struct {
    requests: std.atomic.Value(u64) = .init(0),
    status_2xx: std.atomic.Value(u64) = .init(0),
    status_3xx: std.atomic.Value(u64) = .init(0),
    status_4xx: std.atomic.Value(u64) = .init(0),
    status_5xx: std.atomic.Value(u64) = .init(0),
    total_duration_ns: std.atomic.Value(u64) = .init(0),

    pub fn observe(self: *Metrics, status: u16, duration_ns: u64) void {
        _ = self.requests.fetchAdd(1, .monotonic);
        _ = self.total_duration_ns.fetchAdd(duration_ns, .monotonic);
        switch (status / 100) {
            2 => _ = self.status_2xx.fetchAdd(1, .monotonic),
            3 => _ = self.status_3xx.fetchAdd(1, .monotonic),
            4 => _ = self.status_4xx.fetchAdd(1, .monotonic),
            5 => _ = self.status_5xx.fetchAdd(1, .monotonic),
            else => {},
        }
    }

    pub fn snapshot(self: *const Metrics) MetricsSnapshot {
        return .{
            .requests = self.requests.load(.monotonic),
            .status_2xx = self.status_2xx.load(.monotonic),
            .status_3xx = self.status_3xx.load(.monotonic),
            .status_4xx = self.status_4xx.load(.monotonic),
            .status_5xx = self.status_5xx.load(.monotonic),
            .total_duration_ns = self.total_duration_ns.load(.monotonic),
        };
    }
};

/// Runtime-owned instrumentation configuration. The application owns the
/// value and sink lifetime; the runtime only borrows it during serving.
pub const Hooks = struct {
    sink: ?RequestSink = null,
    metrics: ?*Metrics = null,
    sequence: std.atomic.Value(u64) = .init(0),

    pub fn nextRequestId(self: *Hooks, buffer: []u8) []const u8 {
        const sequence = self.sequence.fetchAdd(1, .monotonic) + 1;
        return std.fmt.bufPrint(buffer, "req-{x}", .{sequence}) catch "";
    }

    pub fn record(self: *Hooks, request: RequestRecord) void {
        if (self.metrics) |metrics| metrics.observe(request.status, request.duration_ns);
        if (self.sink) |sink| sink(request);
    }
};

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

test "metrics classify responses and request ids are unique" {
    var metrics = Metrics{};
    metrics.observe(200, 10);
    metrics.observe(429, 20);
    metrics.observe(503, 30);
    const snapshot = metrics.snapshot();
    try std.testing.expectEqual(@as(u64, 3), snapshot.requests);
    try std.testing.expectEqual(@as(u64, 1), snapshot.status_2xx);
    try std.testing.expectEqual(@as(u64, 1), snapshot.status_4xx);
    try std.testing.expectEqual(@as(u64, 1), snapshot.status_5xx);
    try std.testing.expectEqual(@as(u64, 60), snapshot.total_duration_ns);

    var hooks = Hooks{};
    var first: [32]u8 = undefined;
    var second: [32]u8 = undefined;
    try std.testing.expect(!std.mem.eql(u8, hooks.nextRequestId(&first), hooks.nextRequestId(&second)));
}
