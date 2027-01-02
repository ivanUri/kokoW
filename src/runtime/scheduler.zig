//! Repeating background jobs that start and stop with the application. Jobs
//! are process-local: with several instances, each one runs them.
const std = @import("std");
const lifecycle = @import("../core/lifecycle.zig");

const log = std.log.scoped(.scheduler);

const max_jobs = 32;
/// The longest a stop waits for a sleeping job to notice.
const tick_ms = 20;

const Job = struct {
    name: []const u8,
    interval_ms: u64,
    context: *anyopaque,
    run: *const fn (*anyopaque) anyerror!void,
    thread: ?std.Thread = null,
};

/// Must not move once started, and must outlive the application runtime.
pub const Scheduler = struct {
    jobs: [max_jobs]Job = undefined,
    len: usize = 0,
    started: bool = false,
    stopping: std.atomic.Value(bool) = .init(false),

    /// Runs `task(context)` every `interval_ms`, first after one interval. One
    /// job never overlaps itself; a failure is logged and the job continues.
    pub fn every(self: *Scheduler, name: []const u8, interval_ms: u64, context: anytype, comptime task: fn (@TypeOf(context)) anyerror!void) !void {
        if (self.started) return error.SchedulerStarted;
        if (interval_ms == 0) return error.InvalidInterval;
        if (self.len == max_jobs) return error.TooManyJobs;
        const Pointer = @TypeOf(context);
        const Erased = struct {
            fn run(raw: *anyopaque) anyerror!void {
                return task(@ptrCast(@alignCast(raw)));
            }
        };
        comptime std.debug.assert(@typeInfo(Pointer) == .pointer);
        self.jobs[self.len] = .{ .name = name, .interval_ms = interval_ms, .context = @ptrCast(@constCast(context)), .run = Erased.run };
        self.len += 1;
    }

    /// Starts the jobs after startup and joins them at shutdown.
    pub fn install(self: *Scheduler, app: anytype) !void {
        try app.addLifecycleHook(self.hook());
    }

    pub fn hook(self: *Scheduler) lifecycle.Hook {
        return .{ .name = "scheduler", .context = self, .start = startHook, .stop = stopHook };
    }

    fn startHook(raw: *anyopaque) !void {
        const self: *Scheduler = @ptrCast(@alignCast(raw));
        return self.start();
    }

    fn stopHook(raw: *anyopaque) !void {
        const self: *Scheduler = @ptrCast(@alignCast(raw));
        self.stop();
    }

    pub fn start(self: *Scheduler) !void {
        if (self.started) return error.SchedulerStarted;
        self.stopping.store(false, .release);
        self.started = true;
        errdefer self.stop();
        for (self.jobs[0..self.len]) |*job| job.thread = try std.Thread.spawn(.{}, loop, .{ self, job });
    }

    /// Waits for running jobs to finish. Safe to call more than once.
    pub fn stop(self: *Scheduler) void {
        self.stopping.store(true, .release);
        for (self.jobs[0..self.len]) |*job| if (job.thread) |thread| {
            thread.join();
            job.thread = null;
        };
        self.started = false;
    }

    fn loop(self: *Scheduler, job: *const Job) void {
        var threaded = std.Io.Threaded.init_single_threaded;
        const io = threaded.io();
        while (true) {
            const began = std.Io.Timestamp.now(io, .awake);
            while (began.durationTo(std.Io.Timestamp.now(io, .awake)).toMilliseconds() < job.interval_ms) {
                if (self.stopping.load(.acquire)) return;
                std.Io.sleep(io, .fromMilliseconds(tick_ms), .awake) catch return;
            }
            if (self.stopping.load(.acquire)) return;
            job.run(job.context) catch |err| log.warn("job {s} failed: {s}", .{ job.name, @errorName(err) });
        }
    }
};

test "jobs repeat, survive failures and stop" {
    const Counter = struct {
        runs: std.atomic.Value(u32) = .init(0),
        fn run(self: *@This()) anyerror!void {
            if (self.runs.fetchAdd(1, .acq_rel) == 0) return error.FirstRunFails;
        }
    };
    var counter = Counter{};
    var scheduler = Scheduler{};
    try std.testing.expectError(error.InvalidInterval, scheduler.every("zero", 0, &counter, Counter.run));
    try scheduler.every("count", 5, &counter, Counter.run);
    try scheduler.start();
    defer scheduler.stop();
    for (0..1000) |_| {
        if (counter.runs.load(.acquire) >= 3) break;
        try std.Io.sleep(std.testing.io, .fromMilliseconds(5), .awake);
    }
    try std.testing.expect(counter.runs.load(.acquire) >= 3);
    scheduler.stop();
    const after = counter.runs.load(.acquire);
    try std.Io.sleep(std.testing.io, .fromMilliseconds(30), .awake);
    try std.testing.expectEqual(after, counter.runs.load(.acquire));
}
