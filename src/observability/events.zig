//! Transport-neutral observability event contract.
const std = @import("std");

pub const Level = enum { debug, info, warn, err };

pub const Event = struct {
    level: Level,
    name: []const u8,
    message: []const u8 = "",
};

pub const Sink = *const fn (Event) void;

pub const TraceContext = struct {
    trace_id: []const u8 = "",
    span_id: []const u8 = "",
    flags: u8 = 0,
};

fn isHex(value: u8) bool {
    return switch (value) {
        '0'...'9', 'a'...'f', 'A'...'F' => true,
        else => false,
    };
}

fn allZero(value: []const u8) bool {
    for (value) |digit| if (digit != '0') return false;
    return true;
}

/// Parses the W3C traceparent version-00 wire form without allocating.
/// Unsupported versions and zero identifiers are rejected conservatively.
pub fn parseTraceParent(value: []const u8) ?TraceContext {
    if (value.len != 55 or value[2] != '-' or value[35] != '-' or value[52] != '-') return null;
    if (value[0] != '0' or value[1] != '0') return null;
    const trace_id = value[3..35];
    const span_id = value[36..52];
    const flags = value[53..55];
    for (trace_id) |digit| if (!isHex(digit)) return null;
    for (span_id) |digit| if (!isHex(digit)) return null;
    for (flags) |digit| if (!isHex(digit)) return null;
    if (allZero(trace_id) or allZero(span_id)) return null;
    return .{ .trace_id = trace_id, .span_id = span_id, .flags = std.fmt.parseUnsigned(u8, flags, 16) catch return null };
}

/// Request metadata intentionally contains only the normalized path. Query
/// strings, headers and bodies are excluded so an application sink cannot
/// accidentally receive common credential-bearing request material.
pub const RequestRecord = struct {
    request_id: []const u8,
    method: []const u8,
    path: []const u8,
    trace_id: []const u8 = "",
    span_id: []const u8 = "",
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
    accepted_connections: u64,
    active_connections: u64,
    queued_tasks: u64,
    queue_rejections: u64,
    timeouts: u64,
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
    accepted_connections: std.atomic.Value(u64) = .init(0),
    active_connections: std.atomic.Value(u64) = .init(0),
    queued_tasks: std.atomic.Value(u64) = .init(0),
    queue_rejections: std.atomic.Value(u64) = .init(0),
    timeouts: std.atomic.Value(u64) = .init(0),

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
            .accepted_connections = self.accepted_connections.load(.monotonic),
            .active_connections = self.active_connections.load(.monotonic),
            .queued_tasks = self.queued_tasks.load(.monotonic),
            .queue_rejections = self.queue_rejections.load(.monotonic),
            .timeouts = self.timeouts.load(.monotonic),
        };
    }

    pub fn recordAcceptedConnection(self: *Metrics) void {
        _ = self.accepted_connections.fetchAdd(1, .monotonic);
    }

    pub fn recordConnectionStarted(self: *Metrics) void {
        _ = self.active_connections.fetchAdd(1, .monotonic);
    }

    pub fn recordConnectionFinished(self: *Metrics) void {
        _ = self.active_connections.fetchSub(1, .monotonic);
    }

    pub fn recordQueueRejection(self: *Metrics) void {
        _ = self.queue_rejections.fetchAdd(1, .monotonic);
    }

    pub fn recordTimeout(self: *Metrics) void {
        _ = self.timeouts.fetchAdd(1, .monotonic);
    }

    pub fn setQueuedTasks(self: *Metrics, queued: usize) void {
        self.queued_tasks.store(@intCast(queued), .monotonic);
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
    metrics.recordAcceptedConnection();
    metrics.recordConnectionStarted();
    metrics.recordQueueRejection();
    metrics.recordTimeout();
    metrics.setQueuedTasks(3);
    metrics.recordConnectionFinished();
    const runtime_snapshot = metrics.snapshot();
    try std.testing.expectEqual(@as(u64, 1), runtime_snapshot.accepted_connections);
    try std.testing.expectEqual(@as(u64, 0), runtime_snapshot.active_connections);
    try std.testing.expectEqual(@as(u64, 3), runtime_snapshot.queued_tasks);
    try std.testing.expectEqual(@as(u64, 1), runtime_snapshot.queue_rejections);
    try std.testing.expectEqual(@as(u64, 1), runtime_snapshot.timeouts);

    var hooks = Hooks{};
    var first: [32]u8 = undefined;
    var second: [32]u8 = undefined;
    try std.testing.expect(!std.mem.eql(u8, hooks.nextRequestId(&first), hooks.nextRequestId(&second)));
}

test "traceparent parser accepts valid version zero and rejects unsafe forms" {
    const parsed = parseTraceParent("00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01").?;
    try std.testing.expectEqualStrings("4bf92f3577b34da6a3ce929d0e0e4736", parsed.trace_id);
    try std.testing.expectEqualStrings("00f067aa0ba902b7", parsed.span_id);
    try std.testing.expectEqual(@as(u8, 1), parsed.flags);
    try std.testing.expect(parseTraceParent("00-00000000000000000000000000000000-00f067aa0ba902b7-01") == null);
    try std.testing.expect(parseTraceParent("01-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01") == null);
}
