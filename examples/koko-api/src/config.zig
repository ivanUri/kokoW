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
        const conninfo: []const u8 = if (args.len > 2) args[2] else if (environment.get("DATABASE_URL")) |value| blk: {
            owned_conninfo = try init.gpa.dupe(u8, value);
            break :blk owned_conninfo.?;
        } else blk: {
            owned_conninfo = try buildConninfo(init.gpa, environment);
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
        if (self.owned_conninfo) |conninfo| self.allocator.free(conninfo);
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

fn buildConninfo(allocator: std.mem.Allocator, environment: *const w.env.Environment) ![]u8 {
    const db_host = environment.get("DB_HOST") orelse "127.0.0.1";
    const db_port = environment.get("DB_PORT") orelse "5432";
    _ = std.fmt.parseInt(u16, db_port, 10) catch return error.InvalidDatabasePort;
    const db_name = environment.get("DB_NAME") orelse "kokow";
    const db_user = environment.get("DB_USER") orelse "postgres";
    const db_password = environment.get("DB_PASSWORD") orelse return error.DatabasePasswordMissing;

    var conninfo: std.ArrayList(u8) = .empty;
    errdefer conninfo.deinit(allocator);
    try appendConninfoValue(allocator, &conninfo, "host", db_host);
    try appendConninfoValue(allocator, &conninfo, "port", db_port);
    try appendConninfoValue(allocator, &conninfo, "dbname", db_name);
    try appendConninfoValue(allocator, &conninfo, "user", db_user);
    try appendConninfoValue(allocator, &conninfo, "password", db_password);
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
