//! PostgreSQL libpq adapter for the vendor-neutral database engine.
//!
//! This file is intentionally outside the default root build. Consumers enable
//! it from an example/application build and link the PostgreSQL libpq library.
const std = @import("std");
const database = @import("kokow").database;
const c = @import("c");

const max_columns = 128;

pub const Options = struct {
    connect_timeout_seconds: ?u16 = null,
    statement_timeout_ms: ?u32 = null,
    lock_timeout_ms: ?u32 = null,
};

pub const Postgres = struct {
    allocator: std.mem.Allocator,
    conninfo: [:0]u8,
    options: Options,

    pub fn init(allocator: std.mem.Allocator, conninfo: []const u8) !Postgres {
        return initWithOptions(allocator, conninfo, .{});
    }

    pub fn initWithOptions(allocator: std.mem.Allocator, conninfo: []const u8, options: Options) !Postgres {
        if (options.connect_timeout_seconds) |value| if (value == 0) return error.InvalidTimeout;
        if (options.statement_timeout_ms) |value| if (value == 0 or value > std.math.maxInt(i32)) return error.InvalidTimeout;
        if (options.lock_timeout_ms) |value| if (value == 0 or value > std.math.maxInt(i32)) return error.InvalidTimeout;
        if (conninfo.len == 0 or std.mem.indexOfScalar(u8, conninfo, 0) != null) return error.InvalidConnectionString;
        const owned = try allocator.allocSentinel(u8, conninfo.len, 0);
        @memcpy(owned[0..conninfo.len], conninfo);
        return .{ .allocator = allocator, .conninfo = owned, .options = options };
    }

    pub fn deinit(self: *Postgres) void {
        std.crypto.secureZero(u8, self.conninfo);
        self.allocator.free(self.conninfo);
        self.* = undefined;
    }

    pub fn driver(self: *Postgres) database.Driver {
        return .{
            .name = "postgres",
            .context = self,
            .connect = connect,
            .close = close,
            .is_healthy = healthy,
            .execute = execute,
            .query = query,
            .begin = begin,
            .commit = commit,
            .rollback = rollback,
            .current_migration = currentMigration,
            .record_migration = recordMigration,
        };
    }
};

const EncodedParam = struct {
    bytes: []u8,
    length: c_int,
    format: c_int,
};

fn connection(handle: *anyopaque) *c.pg_conn {
    return @ptrCast(@alignCast(handle));
}

fn resultStatus(result: *c.pg_result) c.ExecStatusType {
    return c.PQresultStatus(result);
}

fn connect(context: *anyopaque, _: std.mem.Allocator) !*anyopaque {
    const postgres: *Postgres = @ptrCast(@alignCast(context));
    const conn = if (postgres.options.connect_timeout_seconds) |seconds| blk: {
        const timeout = try std.fmt.allocPrintSentinel(postgres.allocator, "{d}", .{seconds}, 0);
        defer postgres.allocator.free(timeout);
        const keys = [_][*c]const u8{ "dbname", "connect_timeout", null };
        const values = [_][*c]const u8{ postgres.conninfo.ptr, timeout.ptr, null };
        break :blk c.PQconnectdbParams(&keys, &values, 1);
    } else c.PQconnectdb(postgres.conninfo.ptr);
    const opened = conn orelse return error.ConnectionFailed;
    errdefer c.PQfinish(opened);
    if (c.PQstatus(opened) != c.CONNECTION_OK) return error.ConnectionFailed;
    if (postgres.options.statement_timeout_ms) |value| try configureTimeout(postgres, opened, "statement_timeout", value);
    if (postgres.options.lock_timeout_ms) |value| try configureTimeout(postgres, opened, "lock_timeout", value);
    return @ptrCast(opened);
}

fn configureTimeout(postgres: *Postgres, conn: *c.pg_conn, name: []const u8, milliseconds: u32) !void {
    var arena = std.heap.ArenaAllocator.init(postgres.allocator);
    defer arena.deinit();
    const result = try executeParams(conn, arena.allocator(), .{
        .sql = "SELECT set_config($1, $2, false)",
        .params = &.{ .{ .text = name }, .{ .unsigned = milliseconds } },
    });
    defer c.PQclear(result);
    if (resultStatus(result) != c.PGRES_TUPLES_OK) return error.ConnectionFailed;
}

fn healthy(_: *anyopaque, handle: *anyopaque) bool {
    const conn = connection(handle);
    return c.PQstatus(conn) == c.CONNECTION_OK and c.PQtransactionStatus(conn) == c.PQTRANS_IDLE;
}

fn close(_: *anyopaque, handle: *anyopaque) !void {
    c.PQfinish(connection(handle));
}

fn execute(context: *anyopaque, handle: *anyopaque, statement: database.Query) !database.ExecResult {
    const postgres: *Postgres = @ptrCast(@alignCast(context));
    var arena = std.heap.ArenaAllocator.init(postgres.allocator);
    defer arena.deinit();
    const result = try executeParams(connection(handle), arena.allocator(), statement);
    defer c.PQclear(result);
    return commandResult(result) catch return error.ExecuteFailed;
}

fn query(context: *anyopaque, handle: *anyopaque, statement: database.Query, output: *database.Result) !void {
    const postgres: *Postgres = @ptrCast(@alignCast(context));
    var arena = std.heap.ArenaAllocator.init(postgres.allocator);
    defer arena.deinit();
    const result = try executeParams(connection(handle), arena.allocator(), statement);
    defer c.PQclear(result);
    if (resultStatus(result) != c.PGRES_TUPLES_OK) return error.QueryFailed;
    const field_count: usize = @intCast(c.PQnfields(result));
    if (field_count > max_columns) return error.TooManyColumns;
    for (0..field_count) |field| {
        const name = c.PQfname(result, @intCast(field)) orelse return error.QueryFailed;
        try output.addColumn(std.mem.span(name));
    }
    const row_count: usize = @intCast(c.PQntuples(result));
    var values: [max_columns]database.Value = undefined;
    for (0..row_count) |row| {
        for (0..field_count) |field| {
            if (c.PQgetisnull(result, @intCast(row), @intCast(field)) != 0) {
                values[field] = .null;
            } else {
                const length: usize = @intCast(c.PQgetlength(result, @intCast(row), @intCast(field)));
                const value = c.PQgetvalue(result, @intCast(row), @intCast(field)) orelse return error.QueryFailed;
                values[field] = .{ .text = @as([*]const u8, @ptrCast(value))[0..length] };
            }
        }
        try output.addRow(values[0..field_count]);
    }
}

fn begin(_: *anyopaque, handle: *anyopaque) !void {
    try executeSimple(connection(handle), "BEGIN");
}

fn commit(_: *anyopaque, handle: *anyopaque) !void {
    try executeSimple(connection(handle), "COMMIT");
}

fn rollback(_: *anyopaque, handle: *anyopaque) !void {
    try executeSimple(connection(handle), "ROLLBACK");
}

fn currentMigration(context: *anyopaque, handle: *anyopaque) !?u64 {
    _ = context;
    try executeSimple(connection(handle), "CREATE TABLE IF NOT EXISTS kokow_schema_migrations (version BIGINT PRIMARY KEY, name TEXT NOT NULL, applied_at TIMESTAMPTZ NOT NULL DEFAULT NOW())");
    const result = c.PQexec(connection(handle), "SELECT COALESCE(MAX(version), 0) FROM kokow_schema_migrations") orelse return error.MigrationReadFailed;
    defer c.PQclear(result);
    if (resultStatus(result) != c.PGRES_TUPLES_OK or c.PQntuples(result) != 1) return error.MigrationReadFailed;
    const value = c.PQgetvalue(result, 0, 0) orelse return error.MigrationReadFailed;
    return std.fmt.parseInt(u64, std.mem.span(value), 10) catch error.MigrationReadFailed;
}

fn recordMigration(context: *anyopaque, handle: *anyopaque, version: u64, name: []const u8) !void {
    const postgres: *Postgres = @ptrCast(@alignCast(context));
    var arena = std.heap.ArenaAllocator.init(postgres.allocator);
    defer arena.deinit();
    const statement = database.Query{
        .sql = "INSERT INTO kokow_schema_migrations (version, name) VALUES ($1, $2)",
        .params = &.{ .{ .unsigned = version }, .{ .text = name } },
    };
    const result = try executeParams(connection(handle), arena.allocator(), statement);
    defer c.PQclear(result);
    if (resultStatus(result) != c.PGRES_COMMAND_OK) return error.MigrationWriteFailed;
}

fn executeSimple(conn: *c.pg_conn, comptime sql: []const u8) !void {
    const result = c.PQexec(conn, @ptrCast(sql.ptr)) orelse return error.DriverFailure;
    defer c.PQclear(result);
    if (resultStatus(result) != c.PGRES_COMMAND_OK) return error.DriverFailure;
}

fn executeParams(conn: *c.pg_conn, allocator: std.mem.Allocator, statement: database.Query) !*c.pg_result {
    try statement.validate();
    const sql = try allocator.allocSentinel(u8, statement.sql.len, 0);
    @memcpy(sql[0..statement.sql.len], statement.sql);
    var encoded: [database.max_parameters]EncodedParam = undefined;
    var values: [database.max_parameters]?[*:0]const u8 = undefined;
    var lengths: [database.max_parameters]c_int = undefined;
    var formats: [database.max_parameters]c_int = undefined;
    for (statement.params, 0..) |value, index| {
        encoded[index] = try encodeParam(allocator, value);
        values[index] = switch (value) {
            .null => null,
            else => @ptrCast(encoded[index].bytes.ptr),
        };
        lengths[index] = encoded[index].length;
        formats[index] = encoded[index].format;
    }
    const result = c.PQexecParams(
        conn,
        sql.ptr,
        @intCast(statement.params.len),
        null,
        @ptrCast(&values),
        @ptrCast(&lengths),
        @ptrCast(&formats),
        0,
    ) orelse return error.DriverFailure;
    return result;
}

fn encodeParam(allocator: std.mem.Allocator, value: database.Value) !EncodedParam {
    return switch (value) {
        .null => .{ .bytes = undefined, .length = 0, .format = 0 },
        .integer => |item| encodeText(allocator, "{d}", .{item}),
        .unsigned => |item| encodeText(allocator, "{d}", .{item}),
        .float => |item| encodeText(allocator, "{d}", .{item}),
        .boolean => |item| encodeText(allocator, "{s}", .{if (item) "true" else "false"}),
        .text => |item| encodeBytes(allocator, item, 0),
        .bytes => |item| encodeBytes(allocator, item, 1),
    };
}

fn encodeText(allocator: std.mem.Allocator, comptime format: []const u8, args: anytype) !EncodedParam {
    const bytes = try std.fmt.allocPrintSentinel(allocator, format, args, 0);
    return .{ .bytes = bytes, .length = @intCast(bytes.len), .format = 0 };
}

fn encodeBytes(allocator: std.mem.Allocator, value: []const u8, format: c_int) !EncodedParam {
    if (format == 0 and std.mem.indexOfScalar(u8, value, 0) != null) return error.InvalidParameter;
    const bytes = try allocator.alloc(u8, value.len + 1);
    @memcpy(bytes[0..value.len], value);
    bytes[value.len] = 0;
    return .{ .bytes = bytes, .length = @intCast(value.len), .format = format };
}

fn commandResult(result: *c.pg_result) !database.ExecResult {
    if (resultStatus(result) != c.PGRES_COMMAND_OK) return error.ExecuteFailed;
    const affected_text = c.PQcmdTuples(result) orelse return .{};
    const affected = std.fmt.parseInt(u64, std.mem.span(affected_text), 10) catch 0;
    const oid = c.PQoidValue(result);
    return .{ .affected_rows = affected, .last_insert_id = if (oid == 0) null else @intCast(oid) };
}

test "postgres driver exposes the generic driver contract" {
    var postgres = try Postgres.init(std.testing.allocator, "host=127.0.0.1 port=1 dbname=unused");
    defer postgres.deinit();
    const driver = postgres.driver();
    try driver.validate();
    try std.testing.expectEqualStrings("postgres", driver.name);
}

test "postgres optional timeouts reject zero and out-of-range values" {
    try std.testing.expectError(error.InvalidTimeout, Postgres.initWithOptions(std.testing.allocator, "dbname=test", .{ .connect_timeout_seconds = 0 }));
    try std.testing.expectError(error.InvalidTimeout, Postgres.initWithOptions(std.testing.allocator, "dbname=test", .{ .statement_timeout_ms = std.math.maxInt(u32) }));
}
