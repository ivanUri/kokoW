//! Bounded worker pool for transport adapters.
//!
//! A Pool owns an accepted Task until the task has run and its optional
//! destroy callback has completed. A rejected Task remains owned by the
//! caller. Pool lifecycle methods are intentionally not concurrent with one
//! another; submit/trySubmit may race with shutdown and are synchronized.
const std = @import("std");

pub const TaskFn = *const fn (*anyopaque) void;
pub const DestroyFn = *const fn (*anyopaque) void;
pub const RequeueFn = *const fn (*anyopaque) ?Task;

pub const Task = struct {
    context: *anyopaque,
    run: TaskFn,
    destroy: ?DestroyFn = null,
    /// Runs after `run` and may return one successor task while the current
    /// task remains the owner of the context. The successor is a queued view
    /// of that same owner; it must not dispose the context independently.
    requeue: ?RequeueFn = null,

    pub fn init(context: *anyopaque, run: TaskFn, destroy: ?DestroyFn) Task {
        return .{ .context = context, .run = run, .destroy = destroy };
    }

    /// Releases task-owned context after the pool has accepted the task.
    /// Calling this for a rejected task is the caller's responsibility.
    pub fn dispose(self: Task) void {
        if (self.destroy) |destroy| destroy(self.context);
    }
};

pub const Options = struct {
    worker_count: usize = 1,
    queue_capacity: usize = 1,
    thread_stack_size: usize = std.Thread.SpawnConfig.default_stack_size,
};

pub const ShutdownMode = enum {
    /// Finish every accepted task before workers exit.
    drain,
    /// Stop admitting work and dispose queued tasks; active tasks finish.
    cancel_pending,
};

pub const State = enum {
    created,
    starting,
    running,
    draining,
    stopping,
    stopped,
};

pub const Stats = struct {
    state: State,
    queued: usize,
    active: usize,
    worker_count: usize,
    queue_capacity: usize,
};

pub const Pool = struct {
    const Self = @This();

    io: std.Io,
    allocator: std.mem.Allocator,
    options: Options,
    queue: []Task,
    workers: []std.Thread,
    mutex: std.Io.Mutex = .init,
    work_available: std.Io.Condition = .init,
    space_available: std.Io.Condition = .init,
    state: State = .created,
    joined: bool = false,
    queue_head: usize = 0,
    queue_len: usize = 0,
    active: usize = 0,
    started_workers: usize = 0,

    pub const InitError = error{
        InvalidWorkerCount,
        InvalidQueueCapacity,
        InvalidThreadStackSize,
    } || std.mem.Allocator.Error;

    pub fn init(io: std.Io, allocator: std.mem.Allocator, options: Options) InitError!Self {
        if (options.worker_count == 0) return error.InvalidWorkerCount;
        if (options.queue_capacity == 0) return error.InvalidQueueCapacity;
        if (options.thread_stack_size == 0) return error.InvalidThreadStackSize;

        const queue = try allocator.alloc(Task, options.queue_capacity);
        errdefer allocator.free(queue);
        const workers = try allocator.alloc(std.Thread, options.worker_count);

        return .{
            .io = io,
            .allocator = allocator,
            .options = options,
            .queue = queue,
            .workers = workers,
        };
    }

    /// Starts the fixed worker set. The Pool address must remain stable after
    /// this call and until deinit; copying a running Pool is not supported.
    pub fn start(self: *Self) !void {
        self.mutex.lockUncancelable(self.io);
        if (self.state != .created) {
            self.mutex.unlock(self.io);
            return error.InvalidState;
        }
        self.state = .starting;
        self.mutex.unlock(self.io);

        while (self.started_workers < self.workers.len) {
            self.workers[self.started_workers] = std.Thread.spawn(
                .{ .stack_size = self.options.thread_stack_size },
                workerMain,
                .{self},
            ) catch |err| {
                self.mutex.lockUncancelable(self.io);
                self.state = .stopping;
                self.work_available.broadcast(self.io);
                self.space_available.broadcast(self.io);
                self.mutex.unlock(self.io);

                for (self.workers[0..self.started_workers]) |worker| worker.join();
                self.mutex.lockUncancelable(self.io);
                self.state = .stopped;
                self.joined = true;
                self.mutex.unlock(self.io);
                return err;
            };
            self.started_workers += 1;
        }

        self.mutex.lockUncancelable(self.io);
        self.state = .running;
        self.work_available.broadcast(self.io);
        self.mutex.unlock(self.io);
    }

    /// Rejects immediately when the bounded queue is full.
    /// On success, ownership of task transfers to the Pool.
    pub fn trySubmit(self: *Self, task: Task) !void {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        try self.ensureAccepting();
        if (self.queue_len == self.queue.len) return error.QueueFull;
        self.enqueueLocked(task);
        self.work_available.signal(self.io);
    }

    /// Applies backpressure by waiting for queue space instead of rejecting
    /// a task. Shutdown wakes the waiter and returns error.Shutdown.
    /// On success, ownership of task transfers to the Pool.
    pub fn submit(self: *Self, task: Task) !void {
        self.mutex.lockUncancelable(self.io);
        while (true) {
            switch (self.state) {
                .created, .starting => {
                    self.mutex.unlock(self.io);
                    return error.NotStarted;
                },
                .running => {},
                .draining, .stopping, .stopped => {
                    self.mutex.unlock(self.io);
                    return error.Shutdown;
                },
            }

            if (self.queue_len < self.queue.len) break;
            self.space_available.waitUncancelable(self.io, &self.mutex);
        }
        self.enqueueLocked(task);
        self.work_available.signal(self.io);
        self.mutex.unlock(self.io);
    }

    pub fn stats(self: *Self) Stats {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return .{
            .state = self.state,
            .queued = self.queue_len,
            .active = self.active,
            .worker_count = self.started_workers,
            .queue_capacity = self.queue.len,
        };
    }

    /// Stops admission. Drain leaves accepted tasks in the queue; cancel_pending
    /// disposes queued tasks before returning. Active tasks are never interrupted.
    pub fn shutdown(self: *Self, mode: ShutdownMode) void {
        self.mutex.lockUncancelable(self.io);
        switch (self.state) {
            .created => {
                self.state = .stopped;
                self.joined = true;
            },
            .starting, .running, .draining => {
                self.state = if (mode == .drain) .draining else .stopping;
            },
            .stopping, .stopped => {},
        }
        self.work_available.broadcast(self.io);
        self.space_available.broadcast(self.io);
        self.mutex.unlock(self.io);

        if (mode == .cancel_pending) self.disposePending();
    }

    /// Joins all workers. Call shutdown first; this is idempotent after a join.
    pub fn join(self: *Self) !void {
        self.mutex.lockUncancelable(self.io);
        if (self.joined) {
            self.mutex.unlock(self.io);
            return;
        }
        if (self.state == .created or self.state == .running or self.state == .starting) {
            self.mutex.unlock(self.io);
            return error.NotShuttingDown;
        }
        const count = self.started_workers;
        self.mutex.unlock(self.io);

        for (self.workers[0..count]) |worker| worker.join();

        self.mutex.lockUncancelable(self.io);
        self.state = .stopped;
        self.joined = true;
        self.mutex.unlock(self.io);
    }

    /// Frees the fixed queue and worker storage after a safe shutdown. It also
    /// performs cancel_pending shutdown so forgotten queued tasks are disposed.
    pub fn deinit(self: *Self) void {
        if (!self.joined) {
            self.shutdown(.cancel_pending);
            self.join() catch unreachable;
        }
        self.allocator.free(self.queue);
        self.allocator.free(self.workers);
        self.* = undefined;
    }

    fn ensureAccepting(self: *Self) !void {
        return switch (self.state) {
            .created, .starting => error.NotStarted,
            .running => {},
            .draining, .stopping, .stopped => error.Shutdown,
        };
    }

    fn enqueueLocked(self: *Self, task: Task) void {
        const index = (self.queue_head + self.queue_len) % self.queue.len;
        self.queue[index] = task;
        self.queue_len += 1;
    }

    fn dequeueLocked(self: *Self) Task {
        const index = self.queue_head;
        const task = self.queue[index];
        self.queue[index] = undefined;
        self.queue_head = (self.queue_head + 1) % self.queue.len;
        self.queue_len -= 1;
        return task;
    }

    fn disposePending(self: *Self) void {
        while (true) {
            self.mutex.lockUncancelable(self.io);
            if (self.queue_len == 0) {
                self.space_available.broadcast(self.io);
                self.mutex.unlock(self.io);
                return;
            }
            const task = self.dequeueLocked();
            self.space_available.signal(self.io);
            self.mutex.unlock(self.io);
            task.dispose();
        }
    }

    fn workerMain(self: *Self) void {
        while (true) {
            self.mutex.lockUncancelable(self.io);
            while (true) {
                if (self.queue_len != 0 and (self.state == .running or self.state == .draining)) {
                    const task = self.dequeueLocked();
                    self.active += 1;
                    self.space_available.signal(self.io);
                    self.mutex.unlock(self.io);

                    task.run(task.context);
                    var retained = false;
                    if (task.requeue) |requeue| if (requeue(task.context)) |next| {
                        retained = true;
                        self.trySubmit(next) catch {
                            retained = false;
                        };
                    };
                    if (!retained) task.dispose();

                    self.mutex.lockUncancelable(self.io);
                    self.active -= 1;
                    if (self.state == .draining and self.queue_len == 0) {
                        self.state = .stopping;
                        self.work_available.broadcast(self.io);
                    }
                    self.mutex.unlock(self.io);
                    break;
                }

                switch (self.state) {
                    .created, .starting, .running => {
                        self.work_available.waitUncancelable(self.io, &self.mutex);
                    },
                    .draining => {
                        self.state = .stopping;
                        self.work_available.broadcast(self.io);
                        self.mutex.unlock(self.io);
                        return;
                    },
                    .stopping, .stopped => {
                        self.mutex.unlock(self.io);
                        return;
                    },
                }
            }
        }
    }
};

const Gate = struct {
    io: std.Io,
    started: std.Io.Event = .unset,
    release: std.Io.Event = .unset,
    ran: std.atomic.Value(usize) = .init(0),
};

fn blockingTask(context: *anyopaque) void {
    const gate: *Gate = @ptrCast(@alignCast(context));
    _ = gate.ran.fetchAdd(1, .monotonic);
    gate.started.set(gate.io);
    gate.release.waitUncancelable(gate.io);
}

fn countTask(context: *anyopaque) void {
    const count: *std.atomic.Value(usize) = @ptrCast(@alignCast(context));
    _ = count.fetchAdd(1, .monotonic);
}

const SubmitThread = struct {
    pool: *Pool,
    task: Task,
    entered: std.Io.Event = .unset,
    done: std.Io.Event = .unset,
    result: ?anyerror = null,
};

fn submitThread(context: *anyopaque) void {
    const state: *SubmitThread = @ptrCast(@alignCast(context));
    state.entered.set(state.pool.io);
    state.pool.submit(state.task) catch |err| {
        state.result = err;
        state.done.set(state.pool.io);
        return;
    };
    state.result = null;
    state.done.set(state.pool.io);
}

const OwnedTask = struct {
    allocator: std.mem.Allocator,
    ran: *std.atomic.Value(usize),
    destroyed: *std.atomic.Value(usize),
};

fn ownedRun(context: *anyopaque) void {
    const owned: *OwnedTask = @ptrCast(@alignCast(context));
    _ = owned.ran.fetchAdd(1, .monotonic);
}

fn ownedDestroy(context: *anyopaque) void {
    const owned: *OwnedTask = @ptrCast(@alignCast(context));
    _ = owned.destroyed.fetchAdd(1, .monotonic);
    owned.allocator.destroy(owned);
}

test "bounded pool rejects work at queue capacity" {
    var pool = try Pool.init(std.testing.io, std.testing.allocator, .{ .worker_count = 1, .queue_capacity = 1 });
    defer pool.deinit();
    try pool.start();

    var gate = Gate{ .io = std.testing.io };
    try pool.trySubmit(Task.init(@ptrCast(&gate), blockingTask, null));
    gate.started.waitUncancelable(std.testing.io);
    try pool.trySubmit(Task.init(@ptrCast(&gate), blockingTask, null));
    try std.testing.expectError(error.QueueFull, pool.trySubmit(Task.init(@ptrCast(&gate), blockingTask, null)));

    gate.release.set(std.testing.io);
    pool.shutdown(.drain);
    try pool.join();
    try std.testing.expectEqual(@as(usize, 2), gate.ran.load(.monotonic));
}

test "submit applies backpressure until queue space is available" {
    var pool = try Pool.init(std.testing.io, std.testing.allocator, .{ .worker_count = 1, .queue_capacity = 1 });
    defer pool.deinit();
    try pool.start();

    var gate = Gate{ .io = std.testing.io };
    var count = std.atomic.Value(usize).init(0);
    try pool.trySubmit(Task.init(@ptrCast(&gate), blockingTask, null));
    gate.started.waitUncancelable(std.testing.io);
    try pool.trySubmit(Task.init(@ptrCast(&gate), blockingTask, null));

    var waiting = SubmitThread{
        .pool = &pool,
        .task = Task.init(@ptrCast(&count), countTask, null),
    };
    var producer = try std.Thread.spawn(.{}, submitThread, .{@as(*anyopaque, @ptrCast(&waiting))});
    waiting.entered.waitUncancelable(std.testing.io);
    gate.release.set(std.testing.io);
    waiting.done.waitUncancelable(std.testing.io);
    producer.join();
    try std.testing.expectEqual(@as(?anyerror, null), waiting.result);

    pool.shutdown(.drain);
    try pool.join();
    try std.testing.expectEqual(@as(usize, 3), gate.ran.load(.monotonic) + count.load(.monotonic));
}

test "cancel pending shutdown disposes queued tasks and rejects new work" {
    var pool = try Pool.init(std.testing.io, std.testing.allocator, .{ .worker_count = 1, .queue_capacity = 2 });
    defer pool.deinit();
    try pool.start();

    var gate = Gate{ .io = std.testing.io };
    var ran = std.atomic.Value(usize).init(0);
    var destroyed = std.atomic.Value(usize).init(0);
    try pool.trySubmit(Task.init(@ptrCast(&gate), blockingTask, null));
    gate.started.waitUncancelable(std.testing.io);

    for (0..2) |_| {
        const owned = try std.testing.allocator.create(OwnedTask);
        owned.* = .{ .allocator = std.testing.allocator, .ran = &ran, .destroyed = &destroyed };
        pool.trySubmit(Task.init(@ptrCast(owned), ownedRun, ownedDestroy)) catch |err| {
            ownedDestroy(@ptrCast(owned));
            return err;
        };
    }

    pool.shutdown(.cancel_pending);
    try std.testing.expectError(error.Shutdown, pool.trySubmit(Task.init(@ptrCast(&ran), countTask, null)));
    gate.release.set(std.testing.io);
    try pool.join();
    try std.testing.expectEqual(@as(usize, 0), ran.load(.monotonic));
    try std.testing.expectEqual(@as(usize, 2), destroyed.load(.monotonic));
}

test "accepted tasks are destroyed exactly once on drain" {
    var pool = try Pool.init(std.testing.io, std.testing.allocator, .{ .worker_count = 2, .queue_capacity = 2 });
    defer pool.deinit();
    try pool.start();

    var ran = std.atomic.Value(usize).init(0);
    var destroyed = std.atomic.Value(usize).init(0);
    for (0..4) |_| {
        const owned = try std.testing.allocator.create(OwnedTask);
        owned.* = .{ .allocator = std.testing.allocator, .ran = &ran, .destroyed = &destroyed };
        pool.submit(Task.init(@ptrCast(owned), ownedRun, ownedDestroy)) catch |err| {
            ownedDestroy(@ptrCast(owned));
            return err;
        };
    }

    pool.shutdown(.drain);
    try pool.join();
    try std.testing.expectEqual(@as(usize, 4), ran.load(.monotonic));
    try std.testing.expectEqual(@as(usize, 4), destroyed.load(.monotonic));
}

const RequeueFixture = struct {
    runs: std.atomic.Value(usize) = .init(0),
    keep: std.atomic.Value(bool) = .init(true),
    releases: std.atomic.Value(usize) = .init(0),
};

fn requeueRun(raw: *anyopaque) void {
    const fixture: *RequeueFixture = @ptrCast(@alignCast(raw));
    const count = fixture.runs.fetchAdd(1, .acq_rel) + 1;
    fixture.keep.store(count < 3, .release);
}

fn requeueNext(raw: *anyopaque) ?Task {
    const fixture: *RequeueFixture = @ptrCast(@alignCast(raw));
    if (!fixture.keep.load(.acquire)) return null;
    return .{ .context = raw, .run = requeueRun, .destroy = requeueDestroy, .requeue = requeueNext };
}

fn requeueDestroy(raw: *anyopaque) void {
    const fixture: *RequeueFixture = @ptrCast(@alignCast(raw));
    _ = fixture.releases.fetchAdd(1, .acq_rel);
}

test "requeued connection work retains ownership until the final turn" {
    var pool = try Pool.init(std.testing.io, std.testing.allocator, .{ .worker_count = 1, .queue_capacity = 2 });
    defer pool.deinit();
    try pool.start();
    var fixture = RequeueFixture{};
    try pool.trySubmit(.{ .context = @ptrCast(&fixture), .run = requeueRun, .destroy = requeueDestroy, .requeue = requeueNext });
    std.Io.sleep(std.testing.io, .fromMilliseconds(50), .awake) catch {};
    pool.shutdown(.drain);
    try pool.join();
    try std.testing.expectEqual(@as(usize, 3), fixture.runs.load(.acquire));
    try std.testing.expectEqual(@as(usize, 1), fixture.releases.load(.acquire));
}

test "pool validates bounded configuration" {
    try std.testing.expectError(error.InvalidWorkerCount, Pool.init(std.testing.io, std.testing.allocator, .{ .worker_count = 0 }));
    try std.testing.expectError(error.InvalidQueueCapacity, Pool.init(std.testing.io, std.testing.allocator, .{ .queue_capacity = 0 }));
    try std.testing.expectError(error.InvalidThreadStackSize, Pool.init(std.testing.io, std.testing.allocator, .{ .thread_stack_size = 0 }));
}
