const std = @import("std");
const w = @import("kokow");

pub const Config = struct {
    allocator: std.mem.Allocator,
    host: []const u8,
    port: u16,
    conninfo: []const u8,
    owned_conninfo: ?[]u8,

    pub fn load(init: std.process.Init, environment: *const w.env.Environment) !Config {
        const args = try init.minimal.args.toSlice(init.arena.allocator());
        const port = if (args.len > 1)
            try parsePort(args[1])
        else
            try parsePort(environment.get("API_PORT") orelse "8090");

        var owned_conninfo: ?[]u8 = null;
        const production = std.mem.eql(u8, environment.get("KOKOW_ENV") orelse "", "production");
        if (production and args.len > 2) return error.SecretArgumentForbidden;
        const conninfo: []const u8 = if (args.len > 2) args[2] else blk: {
            if (try environment.secret(init.gpa, init.io, "DATABASE_URL", 16 * 1024)) |value| {
                owned_conninfo = value.bytes; // ownership transferred; wipe in deinit
                break :blk owned_conninfo.?;
            }
            owned_conninfo = try buildConninfo(init.gpa, init.io, environment);
            break :blk owned_conninfo.?;
        };
        return .{
            .allocator = init.gpa,
            .host = environment.get("API_HOST") orelse "127.0.0.1",
            .port = port,
            .conninfo = conninfo,
            .owned_conninfo = owned_conninfo,
        };
    }

    pub fn deinit(self: *Config) void {
        if (self.owned_conninfo) |conninfo| {
            std.crypto.secureZero(u8, conninfo);
            self.allocator.free(conninfo);
        }
        self.* = undefined;
    }
};

test "config rejects port zero" {
    try std.testing.expectError(error.InvalidPort, parsePort("0"));
}

fn parsePort(value: []const u8) !u16 {
    const port = try std.fmt.parseInt(u16, value, 10);
    if (port == 0) return error.InvalidPort;
    return port;
}

fn buildConninfo(allocator: std.mem.Allocator, io: std.Io, environment: *const w.env.Environment) ![]u8 {
    const db_host = environment.get("DB_HOST") orelse "127.0.0.1";
    const db_port = environment.get("DB_PORT") orelse "5432";
    _ = std.fmt.parseInt(u16, db_port, 10) catch return error.InvalidDatabasePort;
    const db_name = environment.get("DB_NAME") orelse "kokow";
    const db_user = environment.get("DB_USER") orelse "postgres";
    var db_password = (try environment.secret(allocator, io, "DB_PASSWORD", 4096)) orelse return error.DatabasePasswordMissing;
    defer db_password.deinit();

    var conninfo: std.ArrayList(u8) = .empty;
    errdefer {
        std.crypto.secureZero(u8, conninfo.items);
        conninfo.deinit(allocator);
    }
    try appendConninfoValue(allocator, &conninfo, "host", db_host);
    try appendConninfoValue(allocator, &conninfo, "port", db_port);
    try appendConninfoValue(allocator, &conninfo, "dbname", db_name);
    try appendConninfoValue(allocator, &conninfo, "user", db_user);
    try appendConninfoValue(allocator, &conninfo, "password", db_password.bytes);
    return conninfo.toOwnedSlice(allocator);
}

fn appendConninfoValue(allocator: std.mem.Allocator, output: *std.ArrayList(u8), key: []const u8, value: []const u8) !void {
    if (output.items.len != 0) try output.append(allocator, ' ');
    try output.appendSlice(allocator, key);
    try output.append(allocator, '=');
    try output.append(allocator, '\'');
    for (value) |character| {
        if (character == '\\' or character == '\'') try output.append(allocator, '\\');
        try output.append(allocator, character);
    }
    try output.append(allocator, '\'');
}

pub const MigrationMode = enum { serve, migrate_and_serve, migrate_only };

pub fn migrationMode(production: bool, only: ?[]const u8, auto: ?[]const u8) !MigrationMode {
    const migrate_only = try parseFlag(only orelse "0");
    const auto_migrate = try parseFlag(auto orelse if (production) "0" else "1");
    if (migrate_only) return .migrate_only;
    return if (auto_migrate) .migrate_and_serve else .serve;
}

fn parseFlag(value: []const u8) !bool {
    if (std.mem.eql(u8, value, "0")) return false;
    if (std.mem.eql(u8, value, "1")) return true;
    return error.InvalidMigrationMode;
}

test "production starts without implicit migrations; explicit release mode remains available" {
    try std.testing.expectEqual(MigrationMode.serve, try migrationMode(true, null, null));
    try std.testing.expectEqual(MigrationMode.migrate_and_serve, try migrationMode(false, null, null));
    try std.testing.expectEqual(MigrationMode.migrate_only, try migrationMode(true, "1", "0"));
    try std.testing.expectEqual(MigrationMode.migrate_and_serve, try migrationMode(true, null, "1"));
    try std.testing.expectError(error.InvalidMigrationMode, migrationMode(true, "true", "0"));
    try std.testing.expectError(error.InvalidMigrationMode, migrationMode(true, "0", "yes"));
}

/// The demo docs are opt-in, non-production and loopback only. A private
/// staging reverse proxy can supply its own access control on a separate host.
pub fn apiDocsEnabled(compiled: bool, production: bool, flag: ?[]const u8, address: std.Io.net.IpAddress) !bool {
    if (production) return false;
    const enabled = parseFlag(flag orelse "0") catch return error.InvalidApiDocsMode;
    if (!enabled) return false;
    if (!compiled) return error.ApiDocsNotBuilt;
    const loopback = switch (address) {
        .ip4 => |ip| ip.bytes[0] == 127,
        .ip6 => |ip| std.mem.eql(u8, &ip.bytes, &std.Io.net.Ip6Address.loopback(0).bytes),
    };
    if (!loopback) return error.ApiDocsRequireLoopback;
    return true;
}

test "interactive API docs are opt-in, loopback only, and always off in production" {
    const loopback: std.Io.net.IpAddress = .{ .ip4 = .loopback(0) };
    const all: std.Io.net.IpAddress = .{ .ip4 = .unspecified(0) };
    try std.testing.expect(!try apiDocsEnabled(true, false, null, loopback));
    try std.testing.expect(!try apiDocsEnabled(true, true, "1", loopback));
    try std.testing.expect(try apiDocsEnabled(true, false, "1", loopback));
    try std.testing.expect(try apiDocsEnabled(true, false, "1", .{ .ip6 = .loopback(0) }));
    try std.testing.expectError(error.ApiDocsNotBuilt, apiDocsEnabled(false, false, "1", loopback));
    try std.testing.expectError(error.ApiDocsRequireLoopback, apiDocsEnabled(true, false, "1", all));
    try std.testing.expectError(error.InvalidApiDocsMode, apiDocsEnabled(true, false, "yes", loopback));
}
