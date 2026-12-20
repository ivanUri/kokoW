const w = @import("kokow");
const std = @import("std");
const Postgres = @import("postgres").Postgres;
const config = @import("config.zig");
const migrations = @import("migrations.zig");
const seed = @import("seed.zig");

/// The composition root keeps the client at a stable address until Runtime
/// has shut down. The driver context borrows the embedded Postgres instance.
pub const Client = struct {
    postgres: ?Postgres = null,
    database: ?w.database.Database = null,
    setup: w.DatabaseSetup = undefined,

    pub fn configure(self: *Client, allocator: std.mem.Allocator, settings: config.Config) !void {
        try settings.validate();
        const url = settings.url orelse return;
        self.postgres = try Postgres.initWithOptions(allocator, url, .{
            .connect_timeout_seconds = settings.connect_timeout_seconds,
            .statement_timeout_ms = settings.statement_timeout_ms,
            .lock_timeout_ms = settings.lock_timeout_ms,
        });
        errdefer {
            self.postgres.?.deinit();
            self.postgres = null;
        }
        self.database = try w.database.Database.init(allocator, self.postgres.?.driver(), settings.min_connections, settings.max_connections);
    }

    pub fn install(self: *Client, app: *w.Application, seed_enabled: bool, auto_migrate: bool) !void {
        if (self.database) |*database| {
            self.setup = .{
                .database = database,
                .migrations = &migrations.all,
                .seed = if (seed_enabled and auto_migrate) seed.apply else null,
                .migrate_on_start = auto_migrate,
            };
            try w.installDatabase(app, &self.setup);
        }
    }

    /// Runs the versioned schema job as a bounded release action, then closes
    /// the pool before returning so the caller can safely deinitialize Client.
    pub fn migrate(self: *Client) !usize {
        const database = if (self.database) |*db| db else return error.DatabaseUnavailable;
        try database.start();
        const migration_result = database.migrate(&migrations.all);
        database.stop() catch |stop_error| {
            // Preserve the migration failure when both the work and cleanup
            // fail; otherwise report the cleanup boundary to the release job.
            if (migration_result) |_| return stop_error else |migration_error| return migration_error;
        };
        return migration_result;
    }

    pub fn isReady(self: *const Client) bool {
        return if (self.database) |*database| database.started else false;
    }

    pub fn query(self: *Client, ctx: *w.Context, statement: w.database.Query) !w.database.Result {
        try ctx.check();
        const db = if (self.database) |*database| database else return error.DatabaseUnavailable;
        const options: w.database.AcquireOptions = .{
            .io = ctx.io,
            .timeout_ms = if (ctx.io != null) 1000 else null,
            .cancellation = .{ .context = ctx, .is_cancelled = cancelled },
        };
        return db.queryWithOptions(options, ctx.allocator, statement) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.DatabaseUnavailable,
        };
    }

    fn cancelled(raw: *anyopaque) bool {
        const ctx: *const w.Context = @ptrCast(@alignCast(raw));
        ctx.check() catch return true;
        return false;
    }

    pub fn deinit(self: *Client) void {
        if (self.database) |*database| database.deinit() catch unreachable;
        if (self.postgres) |*postgres| postgres.deinit();
        self.* = .{};
    }
};
