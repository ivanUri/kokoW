//! Vendor-neutral database engine contract.
//!
//! The framework owns pool admission, lease lifetime, transaction semantics,
//! bounded query inputs and migration ordering. A driver owns wire protocol,
//! authentication, SQL dialect and concrete connection handles. This keeps the
//! default KokoW package dependency-free while allowing PostgreSQL, MySQL,
//! SQLite, Mongo-like or application-owned drivers to share one API.
const std = @import("std");
const lifecycle = @import("../core/lifecycle.zig");

const SpinLock = struct {
    state: std.atomic.Value(bool) = .init(false),

    fn lock(self: *SpinLock) void {
        while (self.state.cmpxchgWeak(false, true, .acquire, .monotonic) != null) std.Thread.yield() catch {};
    }

    fn unlock(self: *SpinLock) void {
        self.state.store(false, .release);
    }
};

pub const max_connections = 128;
pub const max_query_bytes = 64 * 1024;
pub const max_parameters = 128;

pub const Value = union(enum) {
    null,
    integer: i64,
    unsigned: u64,
    float: f64,
    boolean: bool,
    text: []const u8,
    bytes: []const u8,
};

pub const Query = struct {
    sql: []const u8,
    params: []const Value = &.{},

    pub fn validate(self: Query) !void {
        if (self.sql.len == 0 or self.sql.len > max_query_bytes) return error.InvalidQuery;
        if (self.params.len > max_parameters) return error.TooManyParameters;
    }
};

pub const ExecResult = struct {
    affected_rows: u64 = 0,
    last_insert_id: ?u64 = null,
};

pub const Column = struct {
    name: []const u8,
};

/// Result owns all column names, row arrays and text/byte copies through its
/// private arena. Driver implementations should use addColumn/addRow rather
/// than returning pointers into a reusable network buffer.
pub const Result = struct {
    allocator: std.mem.Allocator,
    arena: std.heap.ArenaAllocator,
    columns: std.ArrayList(Column) = .empty,
    rows: std.ArrayList([]const Value) = .empty,

    pub fn init(allocator: std.mem.Allocator) Result {
        return .{ .allocator = allocator, .arena = std.heap.ArenaAllocator.init(allocator) };
    }

    pub fn deinit(self: *Result) void {
        self.columns.deinit(self.allocator);
        self.rows.deinit(self.allocator);
        self.arena.deinit();
        self.* = undefined;
    }

    pub fn addColumn(self: *Result, name: []const u8) !void {
        const copied = try self.arena.allocator().dupe(u8, name);
        try self.columns.append(self.allocator, .{ .name = copied });
    }

    pub fn addRow(self: *Result, values: []const Value) !void {
        const copied = try self.arena.allocator().alloc(Value, values.len);
        for (values, 0..) |value, index| copied[index] = try copyValue(self.arena.allocator(), value);
        try self.rows.append(self.allocator, copied);
    }

    pub fn row(self: *const Result, index: usize) ?[]const Value {
        if (index >= self.rows.items.len) return null;
        return self.rows.items[index];
    }

    pub fn column(self: *const Result, index: usize) ?Column {
        if (index >= self.columns.items.len) return null;
        return self.columns.items[index];
    }

    fn copyValue(allocator: std.mem.Allocator, value: Value) !Value {
        return switch (value) {
            .null => .null,
            .integer => |item| .{ .integer = item },
            .unsigned => |item| .{ .unsigned = item },
            .float => |item| .{ .float = item },
            .boolean => |item| .{ .boolean = item },
            .text => |item| .{ .text = try allocator.dupe(u8, item) },
            .bytes => |item| .{ .bytes = try allocator.dupe(u8, item) },
        };
    }
};

pub const CancelCheck = struct {
    context: *anyopaque,
    is_cancelled: *const fn (*anyopaque) bool,
};

pub const AcquireOptions = struct {
    /// A null timeout means fail immediately when all connections are busy.
    /// A non-null timeout requires `io` so the deadline uses a monotonic clock.
    timeout_ms: ?u64 = null,
    io: ?std.Io = null,
    cancellation: ?CancelCheck = null,
};

pub const ConnectFn = *const fn (*anyopaque, std.mem.Allocator) anyerror!*anyopaque;
pub const CloseFn = *const fn (*anyopaque, *anyopaque) anyerror!void;
pub const HealthFn = *const fn (*anyopaque, *anyopaque) bool;
pub const ExecuteFn = *const fn (*anyopaque, *anyopaque, Query) anyerror!ExecResult;
pub const QueryFn = *const fn (*anyopaque, *anyopaque, Query, *Result) anyerror!void;
pub const TransactionFn = *const fn (*anyopaque, *anyopaque) anyerror!void;
pub const CurrentMigrationFn = *const fn (*anyopaque, *anyopaque) anyerror!?u64;
pub const RecordMigrationFn = *const fn (*anyopaque, *anyopaque, u64, []const u8) anyerror!void;
pub const RemoveMigrationFn = *const fn (*anyopaque, *anyopaque, u64) anyerror!void;
pub const ScriptFn = *const fn (*anyopaque, *anyopaque, []const u8) anyerror!void;

/// Drivers are deliberately callback-based so no concrete database library
/// enters the default build. A driver context is application-owned and must
/// remain alive for the Database lifetime.
pub const Driver = struct {
    name: []const u8,
    context: *anyopaque,
    /// May be called from several threads at once.
    connect: ConnectFn,
    close: CloseFn,
    /// Optional cheap check of an idle handle before assigning a new lease.
    /// A false result retires it; failed SQL is never replayed.
    is_healthy: ?HealthFn = null,
    execute: ExecuteFn,
    query: QueryFn,
    begin: ?TransactionFn = null,
    commit: ?TransactionFn = null,
    rollback: ?TransactionFn = null,
    /// Called inside the migration transaction, before anything is applied. A
    /// driver for a shared server takes its migration lock here.
    current_migration: ?CurrentMigrationFn = null,
    record_migration: ?RecordMigrationFn = null,
    /// Needed by `Database.rollback`.
    remove_migration: ?RemoveMigrationFn = null,
    /// Runs migration SQL that may hold several statements. Without it a
    /// migration goes through `execute`.
    run_script: ?ScriptFn = null,

    pub fn validate(self: Driver) !void {
        if (self.name.len == 0) return error.InvalidDriverName;
        const transaction_callbacks = @as(usize, @intFromBool(self.begin != null)) +
            @as(usize, @intFromBool(self.commit != null)) + @as(usize, @intFromBool(self.rollback != null));
        if (transaction_callbacks != 0 and transaction_callbacks != 3) return error.IncompleteTransactionDriver;
        const migration_callbacks = @as(usize, @intFromBool(self.current_migration != null)) +
            @as(usize, @intFromBool(self.record_migration != null));
        if (migration_callbacks != 0 and migration_callbacks != 2) return error.IncompleteMigrationDriver;
    }
};

const Slot = struct {
    handle: ?*anyopaque = null,
    busy: bool = false,
};

pub const Lease = struct {
    database: *Database,
    slot_index: usize,
    released: bool = false,

    pub fn execute(self: *Lease, statement: Query) !ExecResult {
        try self.ensureOpen();
        try statement.validate();
        return self.database.executeOnSlot(self.slot_index, statement);
    }

    pub fn query(self: *Lease, allocator: std.mem.Allocator, statement: Query) !Result {
        try self.ensureOpen();
        try statement.validate();
        return self.database.queryOnSlot(self.slot_index, allocator, statement);
    }

    pub fn begin(self: *Lease) !Transaction {
        try self.ensureOpen();
        const driver = self.database.driver;
        const begin_fn = driver.begin orelse return error.TransactionsUnsupported;
        const handle = self.database.slotHandle(self.slot_index) orelse return error.ConnectionLost;
        begin_fn(driver.context, handle) catch |err| return mapDriverError(err, error.TransactionBeginFailed);
        return .{ .lease = self };
    }

    pub fn release(self: *Lease) void {
        if (self.released) return;
        self.database.release(self.slot_index);
        self.released = true;
    }

    fn ensureOpen(self: *const Lease) !void {
        if (self.released) return error.LeaseReleased;
        if (!self.database.started) return error.DatabaseNotStarted;
        if (self.database.slotHandle(self.slot_index) == null) return error.ConnectionLost;
    }
};

pub const Transaction = struct {
    lease: *Lease,
    state: State = .active,

    const State = enum { active, committed, rolled_back };

    pub fn execute(self: *Transaction, statement: Query) !ExecResult {
        try self.ensureActive();
        return self.lease.execute(statement);
    }

    pub fn query(self: *Transaction, allocator: std.mem.Allocator, statement: Query) !Result {
        try self.ensureActive();
        return self.lease.query(allocator, statement);
    }

    pub fn commit(self: *Transaction) !void {
        try self.ensureActive();
        const driver = self.lease.database.driver;
        const commit_fn = driver.commit orelse return error.TransactionsUnsupported;
        const handle = self.lease.database.slotHandle(self.lease.slot_index) orelse return error.ConnectionLost;
        commit_fn(driver.context, handle) catch |err| return mapDriverError(err, error.TransactionCommitFailed);
        self.state = .committed;
    }

    pub fn rollback(self: *Transaction) !void {
        if (self.state != .active) return;
        const driver = self.lease.database.driver;
        const rollback_fn = driver.rollback orelse return error.TransactionsUnsupported;
        const handle = self.lease.database.slotHandle(self.lease.slot_index) orelse return error.ConnectionLost;
        rollback_fn(driver.context, handle) catch |err| return mapDriverError(err, error.TransactionRollbackFailed);
        self.state = .rolled_back;
    }

    pub fn deinit(self: *Transaction) void {
        self.rollback() catch {};
    }

    fn ensureActive(self: *const Transaction) !void {
        if (self.state != .active) return error.TransactionClosed;
        try self.lease.ensureOpen();
    }
};

pub const Migration = struct {
    version: u64,
    name: []const u8,
    up_sql: []const u8,
    down_sql: []const u8 = "",
};

pub const Database = struct {
    allocator: std.mem.Allocator,
    driver: Driver,
    slots: []Slot,
    min_connections: usize,
    max_connections: usize,
    mutex: SpinLock = .{},
    started: bool = false,
    deinitialized: bool = false,
    name: []const u8,

    pub fn init(allocator: std.mem.Allocator, driver: Driver, min: usize, max: usize) !Database {
        try driver.validate();
        if (min == 0 or max == 0 or min > max or max > max_connections) return error.InvalidPoolSize;
        const slots = try allocator.alloc(Slot, max);
        @memset(slots, .{});
        return .{ .allocator = allocator, .driver = driver, .slots = slots, .min_connections = min, .max_connections = max, .name = driver.name };
    }

    pub fn deinit(self: *Database) !void {
        if (self.deinitialized) return;
        if (self.started) return error.DatabaseStillStarted;
        self.allocator.free(self.slots);
        self.deinitialized = true;
    }

    pub fn lifecycleHook(self: *Database) lifecycle.Hook {
        return .{ .name = self.name, .context = self, .start = startHook, .stop = stopHook };
    }

    /// Installs the database as a typed application service and lifecycle
    /// resource. The builder remains generic and never imports this adapter.
    pub fn install(self: *Database, builder: anytype) !void {
        try builder.provide(Database, self);
        try builder.addLifecycleHook(self.lifecycleHook());
    }

    pub fn start(self: *Database) !void {
        self.mutex.lock();
        defer self.mutex.unlock();
        if (self.deinitialized) return error.DatabaseDeinitialized;
        if (self.started) return error.DatabaseAlreadyStarted;
        var connected: usize = 0;
        while (connected < self.min_connections) : (connected += 1) {
            const handle = self.driver.connect(self.driver.context, self.allocator) catch |err| {
                var index: usize = 0;
                while (index < connected) : (index += 1) {
                    if (self.slots[index].handle) |existing| self.driver.close(self.driver.context, existing) catch {};
                    self.slots[index] = .{};
                }
                return mapDriverError(err, error.ConnectionFailed);
            };
            self.slots[connected] = .{ .handle = handle };
        }
        self.started = true;
    }

    pub fn stop(self: *Database) !void {
        self.mutex.lock();
        defer self.mutex.unlock();
        if (!self.started) return;
        for (self.slots) |slot| if (slot.busy) return error.DatabaseBusy;
        var first_error: ?anyerror = null;
        for (self.slots, 0..) |*slot, index| {
            if (slot.handle) |handle| {
                self.driver.close(self.driver.context, handle) catch |err| {
                    if (first_error == null) first_error = mapDriverError(err, error.ConnectionCloseFailed);
                };
                self.slots[index] = .{};
            }
        }
        self.started = false;
        if (first_error) |err| return err;
    }

    pub fn acquire(self: *Database, options: AcquireOptions) !Lease {
        if (self.deinitialized) return error.DatabaseDeinitialized;
        var deadline: ?std.Io.Clock.Timestamp = null;
        if (options.timeout_ms) |timeout| {
            const io = options.io orelse return error.IoRequiredForTimeout;
            const nanos = std.math.mul(u64, timeout, std.time.ns_per_ms) catch return error.InvalidAcquireTimeout;
            const duration: std.Io.Clock.Duration = .{ .raw = .{ .nanoseconds = @intCast(nanos) }, .clock = .awake };
            deadline = std.Io.Clock.Timestamp.fromNow(io, duration);
        }

        var first_attempt = true;
        acquire_loop: while (true) {
            if (options.cancellation) |cancellation| if (cancellation.is_cancelled(cancellation.context)) return error.Canceled;
            if (!first_attempt) {
                if (deadline) |when| if (std.Io.Clock.Timestamp.compare(when, .lte, std.Io.Clock.Timestamp.now(options.io.?, .awake))) return error.AcquireTimeout;
            }
            first_attempt = false;
            self.mutex.lock();
            if (!self.started) {
                self.mutex.unlock();
                return error.DatabaseNotStarted;
            }
            for (self.slots, 0..) |*slot, index| {
                if (slot.handle) |handle| {
                    if (slot.busy) continue;
                    slot.busy = true;
                    self.mutex.unlock();
                    if (self.driver.is_healthy) |healthy| {
                        if (!healthy(self.driver.context, handle)) {
                            const closed = self.driver.close(self.driver.context, handle);
                            self.mutex.lock();
                            self.slots[index] = .{};
                            self.mutex.unlock();
                            closed catch |err| return mapDriverError(err, error.ConnectionCloseFailed);
                            continue :acquire_loop;
                        }
                    }
                    return .{ .database = self, .slot_index = index };
                }
            }
            // Reserve an empty slot while locked, then establish the connection
            // outside the pool lock. Other threads can use/release live leases.
            // Several may be dialing at once: a burst must not see an
            // exhausted pool while slots are still free.
            var dial_slot: ?usize = null;
            for (self.slots, 0..) |slot, index| {
                if (slot.handle == null and !slot.busy and dial_slot == null) dial_slot = index;
            }
            {
                if (dial_slot) |index| {
                    self.slots[index].busy = true;
                    self.mutex.unlock();
                    const handle = self.driver.connect(self.driver.context, self.allocator) catch |err| {
                        self.release(index);
                        return mapDriverError(err, error.ConnectionFailed);
                    };
                    self.mutex.lock();
                    self.slots[index].handle = handle;
                    self.mutex.unlock();
                    // The synchronous driver cannot be interrupted mid-connect.
                    // Return the connected slot to the pool if the caller's
                    // acquisition budget was exhausted while dialing.
                    var lease = Lease{ .database = self, .slot_index = index };
                    if (options.cancellation) |cancellation| if (cancellation.is_cancelled(cancellation.context)) {
                        lease.release();
                        return error.Canceled;
                    };
                    if (deadline) |when| if (std.Io.Clock.Timestamp.compare(when, .lte, std.Io.Clock.Timestamp.now(options.io.?, .awake))) {
                        lease.release();
                        return error.AcquireTimeout;
                    };
                    return lease;
                }
            }
            self.mutex.unlock();

            // An IO handle alone does not opt into waiting for a lease.
            if (deadline == null) return error.PoolExhausted;
            std.Thread.yield() catch {};
        }
    }

    pub fn execute(self: *Database, statement: Query) !ExecResult {
        return self.executeWithOptions(.{}, statement);
    }

    pub fn executeWithOptions(self: *Database, options: AcquireOptions, statement: Query) !ExecResult {
        var lease = try self.acquire(options);
        defer lease.release();
        return lease.execute(statement);
    }

    pub fn query(self: *Database, allocator: std.mem.Allocator, statement: Query) !Result {
        return self.queryWithOptions(.{}, allocator, statement);
    }

    pub fn queryWithOptions(self: *Database, options: AcquireOptions, allocator: std.mem.Allocator, statement: Query) !Result {
        var lease = try self.acquire(options);
        defer lease.release();
        return lease.query(allocator, statement);
    }

    pub fn transaction(self: *Database, options: AcquireOptions, callback: *const fn (*Transaction) anyerror!void) !void {
        var lease = try self.acquire(options);
        defer lease.release();
        var tx = try lease.begin();
        callback(&tx) catch |err| {
            tx.rollback() catch {};
            return err;
        };
        tx.commit() catch |err| {
            tx.rollback() catch {};
            return err;
        };
    }

    pub fn migrate(self: *Database, migrations: []const Migration) !usize {
        if (migrations.len == 0) return 0;
        for (migrations, 0..) |migration, index| {
            if (migration.version == 0 or migration.name.len == 0 or migration.up_sql.len == 0) return error.InvalidMigration;
            if (index > 0 and migration.version <= migrations[index - 1].version) return error.MigrationsNotOrdered;
        }
        const record_fn = self.driver.record_migration orelse return error.MigrationsUnsupported;
        const current_fn = self.driver.current_migration orelse return error.MigrationsUnsupported;
        var lease = try self.acquire(.{});
        defer lease.release();
        const handle = self.slotHandle(lease.slot_index) orelse return error.ConnectionLost;
        var tx = try lease.begin();
        defer tx.deinit();
        const current_value = current_fn(self.driver.context, handle) catch |err| return mapDriverError(err, error.MigrationReadFailed);
        const current = current_value orelse 0;
        var count: usize = 0;
        for (migrations) |migration| {
            if (migration.version <= current) continue;
            try self.runMigrationSql(&tx, handle, migration.up_sql);
            record_fn(self.driver.context, handle, migration.version, migration.name) catch |err|
                return mapDriverError(err, error.MigrationWriteFailed);
            count += 1;
        }
        try tx.commit();
        return count;
    }

    /// Undoes applied migrations newer than `target`, newest first, in one
    /// transaction. Nothing runs unless every one of them has `down_sql`.
    pub fn rollback(self: *Database, migrations: []const Migration, target: u64) !usize {
        for (migrations, 0..) |migration, index| {
            if (migration.version == 0) return error.InvalidMigration;
            if (index > 0 and migration.version <= migrations[index - 1].version) return error.MigrationsNotOrdered;
        }
        const remove_fn = self.driver.remove_migration orelse return error.MigrationsUnsupported;
        const current_fn = self.driver.current_migration orelse return error.MigrationsUnsupported;
        var lease = try self.acquire(.{});
        defer lease.release();
        const handle = self.slotHandle(lease.slot_index) orelse return error.ConnectionLost;
        var tx = try lease.begin();
        defer tx.deinit();
        const current_value = current_fn(self.driver.context, handle) catch |err| return mapDriverError(err, error.MigrationReadFailed);
        const current = current_value orelse 0;
        if (current <= target) return 0;
        // A newer build applied migrations this one cannot undo.
        if (migrations.len == 0 or migrations[migrations.len - 1].version < current) return error.UnknownMigration;
        for (migrations) |migration| {
            if (migration.version > target and migration.version <= current and migration.down_sql.len == 0)
                return error.MigrationNotReversible;
        }
        var count: usize = 0;
        var index = migrations.len;
        while (index > 0) {
            index -= 1;
            const migration = migrations[index];
            if (migration.version > current or migration.version <= target) continue;
            try self.runMigrationSql(&tx, handle, migration.down_sql);
            remove_fn(self.driver.context, handle, migration.version) catch |err|
                return mapDriverError(err, error.MigrationWriteFailed);
            count += 1;
        }
        try tx.commit();
        return count;
    }

    fn runMigrationSql(self: *Database, tx: *Transaction, handle: *anyopaque, sql: []const u8) !void {
        if (self.driver.run_script) |script| {
            script(self.driver.context, handle, sql) catch |err| return mapDriverError(err, error.ExecuteFailed);
        } else _ = try tx.execute(.{ .sql = sql });
    }

    fn executeOnSlot(self: *Database, index: usize, statement: Query) !ExecResult {
        const handle = self.slotHandle(index) orelse return error.ConnectionLost;
        return self.driver.execute(self.driver.context, handle, statement) catch |err| mapDriverError(err, error.ExecuteFailed);
    }

    fn queryOnSlot(self: *Database, index: usize, allocator: std.mem.Allocator, statement: Query) !Result {
        const handle = self.slotHandle(index) orelse return error.ConnectionLost;
        var result = Result.init(allocator);
        errdefer result.deinit();
        self.driver.query(self.driver.context, handle, statement, &result) catch |err| return mapDriverError(err, error.QueryFailed);
        return result;
    }

    fn slotHandle(self: *Database, index: usize) ?*anyopaque {
        self.mutex.lock();
        defer self.mutex.unlock();
        return self.slots[index].handle;
    }

    fn release(self: *Database, index: usize) void {
        self.mutex.lock();
        self.slots[index].busy = false;
        self.mutex.unlock();
    }

    fn startHook(context: *anyopaque) !void {
        const database: *Database = @ptrCast(@alignCast(context));
        try database.start();
    }

    fn stopHook(context: *anyopaque) !void {
        const database: *Database = @ptrCast(@alignCast(context));
        try database.stop();
    }
};

fn mapDriverError(err: anyerror, fallback: anyerror) anyerror {
    return if (err == error.OutOfMemory) error.OutOfMemory else fallback;
}

const FakeDriver = struct {
    opens: usize = 0,
    closes: usize = 0,
    executes: usize = 0,
    queries: usize = 0,
    begins: usize = 0,
    commits: usize = 0,
    rollbacks: usize = 0,
    current_version: u64 = 0,
    recorded: usize = 0,

    fn connect(context: *anyopaque, _: std.mem.Allocator) !*anyopaque {
        const fake: *FakeDriver = @ptrCast(@alignCast(context));
        fake.opens += 1;
        return context;
    }

    fn close(context: *anyopaque, _: *anyopaque) !void {
        const fake: *FakeDriver = @ptrCast(@alignCast(context));
        fake.closes += 1;
    }

    fn execute(context: *anyopaque, _: *anyopaque, statement: Query) !ExecResult {
        const fake: *FakeDriver = @ptrCast(@alignCast(context));
        fake.executes += 1;
        if (std.mem.eql(u8, statement.sql, "FAIL")) return error.DriverSpecificFailure;
        return .{ .affected_rows = 1, .last_insert_id = 7 };
    }

    fn query(context: *anyopaque, _: *anyopaque, statement: Query, result: *Result) !void {
        const fake: *FakeDriver = @ptrCast(@alignCast(context));
        fake.queries += 1;
        if (std.mem.eql(u8, statement.sql, "FAIL")) return error.DriverSpecificFailure;
        try result.addColumn("value");
        try result.addRow(&.{.{ .text = "ok" }});
    }

    fn begin(context: *anyopaque, _: *anyopaque) !void {
        const fake: *FakeDriver = @ptrCast(@alignCast(context));
        fake.begins += 1;
    }

    fn commit(context: *anyopaque, _: *anyopaque) !void {
        const fake: *FakeDriver = @ptrCast(@alignCast(context));
        fake.commits += 1;
    }

    fn rollback(context: *anyopaque, _: *anyopaque) !void {
        const fake: *FakeDriver = @ptrCast(@alignCast(context));
        fake.rollbacks += 1;
    }

    fn currentMigration(context: *anyopaque, _: *anyopaque) !?u64 {
        const fake: *FakeDriver = @ptrCast(@alignCast(context));
        return fake.current_version;
    }

    fn recordMigration(context: *anyopaque, _: *anyopaque, version: u64, _: []const u8) !void {
        const fake: *FakeDriver = @ptrCast(@alignCast(context));
        fake.current_version = version;
        fake.recorded += 1;
    }

    fn removeMigration(context: *anyopaque, _: *anyopaque, version: u64) !void {
        const fake: *FakeDriver = @ptrCast(@alignCast(context));
        fake.current_version = version - 1;
    }
};

fn fakeDriver(fake: *FakeDriver) Driver {
    return .{
        .name = "fake-db",
        .context = fake,
        .connect = FakeDriver.connect,
        .close = FakeDriver.close,
        .execute = FakeDriver.execute,
        .query = FakeDriver.query,
        .begin = FakeDriver.begin,
        .commit = FakeDriver.commit,
        .rollback = FakeDriver.rollback,
        .current_migration = FakeDriver.currentMigration,
        .record_migration = FakeDriver.recordMigration,
        .remove_migration = FakeDriver.removeMigration,
    };
}

test "rollback undoes newest first and refuses what it cannot undo" {
    var fake = FakeDriver{};
    var database = try Database.init(std.testing.allocator, fakeDriver(&fake), 1, 1);
    defer database.deinit() catch unreachable;
    try database.start();
    defer database.stop() catch {};
    const migrations = [_]Migration{
        .{ .version = 1, .name = "a", .up_sql = "A" },
        .{ .version = 2, .name = "b", .up_sql = "B", .down_sql = "UNDO B" },
        .{ .version = 3, .name = "c", .up_sql = "C", .down_sql = "UNDO C" },
    };
    try std.testing.expectEqual(3, try database.migrate(&migrations));
    try std.testing.expectError(error.MigrationNotReversible, database.rollback(&migrations, 0));
    try std.testing.expectEqual(3, fake.current_version);
    try std.testing.expectError(error.UnknownMigration, database.rollback(migrations[0..2], 1));
    try std.testing.expectEqual(2, try database.rollback(&migrations, 1));
    try std.testing.expectEqual(1, fake.current_version);
    try std.testing.expectEqual(0, try database.rollback(&migrations, 1));
}

test "database pool supports query, execute and transaction lifecycle" {
    var fake = FakeDriver{};
    var database = try Database.init(std.testing.allocator, fakeDriver(&fake), 1, 2);
    defer database.deinit() catch unreachable;
    try database.start();
    const execution = try database.execute(.{ .sql = "INSERT", .params = &.{.{ .integer = 1 }} });
    try std.testing.expectEqual(@as(u64, 1), execution.affected_rows);
    var result = try database.query(std.testing.allocator, .{ .sql = "SELECT" });
    defer result.deinit();
    try std.testing.expectEqual(@as(usize, 1), result.rows.items.len);
    try std.testing.expectEqualStrings("ok", result.row(0).?[0].text);
    const run = struct {
        fn transaction(tx: *Transaction) !void {
            _ = try tx.execute(.{ .sql = "UPDATE" });
        }
    }.transaction;
    try database.transaction(.{}, run);
    try database.stop();
    try std.testing.expectEqual(@as(usize, 1), fake.begins);
    try std.testing.expectEqual(@as(usize, 1), fake.commits);
    try std.testing.expectEqual(@as(usize, 1), fake.closes);
}

test "database pool bounds acquisition and maps driver failures" {
    var fake = FakeDriver{};
    var database = try Database.init(std.testing.allocator, fakeDriver(&fake), 1, 1);
    defer database.deinit() catch unreachable;
    try database.start();
    var lease = try database.acquire(.{});
    defer lease.release();
    try std.testing.expectError(error.PoolExhausted, database.acquire(.{}));
    try std.testing.expectError(error.PoolExhausted, database.acquire(.{ .io = std.testing.io }));
    try std.testing.expectError(error.InvalidAcquireTimeout, database.acquire(.{ .timeout_ms = std.math.maxInt(u64), .io = std.testing.io }));
    var canceled = true;
    const check = struct {
        fn run(context: *anyopaque) bool {
            return @as(*bool, @ptrCast(@alignCast(context))).*;
        }
    }.run;
    try std.testing.expectError(error.Canceled, database.acquire(.{ .timeout_ms = 100, .io = std.testing.io, .cancellation = .{ .context = &canceled, .is_cancelled = check } }));
    try std.testing.expectError(error.ExecuteFailed, lease.execute(.{ .sql = "FAIL" }));
    lease.release();
    // Cancellation is also honored when a free slot is immediately available.
    try std.testing.expectError(error.Canceled, database.acquire(.{ .cancellation = .{ .context = &canceled, .is_cancelled = check } }));
    try database.stop();
}

test "database migrations are ordered, transactional and idempotent" {
    var fake = FakeDriver{};
    var database = try Database.init(std.testing.allocator, fakeDriver(&fake), 1, 1);
    defer database.deinit() catch unreachable;
    try database.start();
    const migrations = [_]Migration{
        .{ .version = 1, .name = "create_users", .up_sql = "CREATE users" },
        .{ .version = 2, .name = "add_email", .up_sql = "ALTER users" },
    };
    try std.testing.expectEqual(@as(usize, 2), try database.migrate(&migrations));
    try std.testing.expectEqual(@as(usize, 0), try database.migrate(&migrations));
    try std.testing.expectEqual(@as(usize, 2), fake.recorded);
    try database.stop();
}

test "database lifecycle hook starts and stops the configured driver" {
    var fake = FakeDriver{};
    var database = try Database.init(std.testing.allocator, fakeDriver(&fake), 1, 1);
    defer database.deinit() catch unreachable;
    const hook = database.lifecycleHook();
    const start = hook.start orelse unreachable;
    const stop = hook.stop orelse unreachable;
    try start(hook.context);
    try stop(hook.context);
    try std.testing.expectEqual(@as(usize, 1), fake.opens);
    try std.testing.expectEqual(@as(usize, 1), fake.closes);
}

test "database installs as a typed service and runtime lifecycle resource" {
    const core_builder = @import("../core/builder.zig");
    var fake = FakeDriver{};
    var database = try Database.init(std.testing.allocator, fakeDriver(&fake), 1, 1);
    defer database.deinit() catch unreachable;
    var builder = try core_builder.Builder.init(std.testing.allocator, .{});
    defer builder.deinit();
    try database.install(&builder);
    var runtime = try builder.build();
    try runtime.start();
    try std.testing.expectEqual(@as(?*Database, &database), runtime.services.?.resolve(Database));
    try runtime.shutdown();
    try runtime.deinit();
    try std.testing.expectEqual(@as(usize, 1), fake.opens);
    try std.testing.expectEqual(@as(usize, 1), fake.closes);
}

test "pool reserves an empty slot without holding the mutex during driver connect" {
    const State = struct {
        db: ?*Database = null,
        opens: usize = 0,
        fn connect(raw: *anyopaque, _: std.mem.Allocator) !*anyopaque {
            const state: *@This() = @ptrCast(@alignCast(raw));
            state.opens += 1;
            if (state.opens > 1 and state.db.?.mutex.state.load(.acquire)) return error.PoolLockHeld;
            return raw;
        }
        fn close(_: *anyopaque, _: *anyopaque) !void {}
        fn execute(_: *anyopaque, _: *anyopaque, _: Query) !ExecResult {
            return .{};
        }
        fn query(_: *anyopaque, _: *anyopaque, _: Query, _: *Result) !void {}
    };
    var state = State{};
    const driver = Driver{ .name = "pool-lock-test", .context = &state, .connect = State.connect, .close = State.close, .execute = State.execute, .query = State.query };
    var db = try Database.init(std.testing.allocator, driver, 1, 2);
    defer db.deinit() catch unreachable;
    state.db = &db;
    try db.start();
    var a = try db.acquire(.{});
    var b = try db.acquire(.{});
    try std.testing.expectEqual(@as(usize, 2), state.opens);
    try std.testing.expectError(error.DatabaseBusy, db.stop());
    b.release();
    a.release();
    try db.stop();
}

test "unhealthy idle pool handles are retired before the next lease" {
    const State = struct {
        healthy: bool = true,
        opens: usize = 0,
        closes: usize = 0,
        fn connect(raw: *anyopaque, _: std.mem.Allocator) !*anyopaque {
            const state: *@This() = @ptrCast(@alignCast(raw));
            state.opens += 1;
            state.healthy = true;
            return raw;
        }
        fn close(raw: *anyopaque, _: *anyopaque) !void {
            const state: *@This() = @ptrCast(@alignCast(raw));
            state.closes += 1;
        }
        fn health(raw: *anyopaque, _: *anyopaque) bool {
            return @as(*@This(), @ptrCast(@alignCast(raw))).healthy;
        }
        fn execute(_: *anyopaque, _: *anyopaque, _: Query) !ExecResult {
            return .{};
        }
        fn query(_: *anyopaque, _: *anyopaque, _: Query, _: *Result) !void {}
    };
    var state = State{};
    var database = try Database.init(std.testing.allocator, .{
        .name = "health-test",
        .context = &state,
        .connect = State.connect,
        .close = State.close,
        .is_healthy = State.health,
        .execute = State.execute,
        .query = State.query,
    }, 1, 1);
    defer database.deinit() catch unreachable;
    try database.start();
    state.healthy = false;
    var lease = try database.acquire(.{});
    try std.testing.expectEqual(@as(usize, 2), state.opens);
    try std.testing.expectEqual(@as(usize, 1), state.closes);
    lease.release();
    try database.stop();
    try std.testing.expectEqual(@as(usize, 2), state.closes);
}

test "a burst on a cold pool does not report it exhausted" {
    const Slow = struct {
        fn connect(context: *anyopaque, _: std.mem.Allocator) !*anyopaque {
            try std.Io.sleep(std.testing.io, .fromMilliseconds(20), .awake);
            return context;
        }
        fn close(_: *anyopaque, _: *anyopaque) !void {}
        fn worker(database: *Database, go: *std.atomic.Value(bool), failures: *std.atomic.Value(u32)) void {
            while (!go.load(.acquire)) std.atomic.spinLoopHint();
            var lease = database.acquire(.{}) catch {
                _ = failures.fetchAdd(1, .acq_rel);
                return;
            };
            // Hold it until every thread has one.
            std.Io.sleep(std.testing.io, .fromMilliseconds(100), .awake) catch {};
            lease.release();
        }
    };
    var fake = FakeDriver{};
    var driver = fakeDriver(&fake);
    driver.connect = Slow.connect;
    driver.close = Slow.close;
    var database = try Database.init(std.testing.allocator, driver, 1, 16);
    defer database.deinit() catch unreachable;
    try database.start();
    defer database.stop() catch {};
    var go: std.atomic.Value(bool) = .init(false);
    var failures: std.atomic.Value(u32) = .init(0);
    var threads: [16]std.Thread = undefined;
    for (&threads) |*thread| thread.* = try std.Thread.spawn(.{}, Slow.worker, .{ &database, &go, &failures });
    go.store(true, .release);
    for (threads) |thread| thread.join();
    try std.testing.expectEqual(0, failures.load(.acquire));
}
