const std = @import("std");
const w = @import("kokow");

pub const Config = struct {
    allocator: std.mem.Allocator,
    port: u16,
    conninfo: []const u8,
    owned_conninfo: ?[]u8,

    pub fn load(init: std.process.Init, environment: *const w.env.Environment) !Config {
        const args = try init.minimal.args.toSlice(init.arena.allocator());
        const port: u16 = if (args.len > 1) try std.fmt.parseInt(u16, args[1], 10) else 8090;
        if (port == 0) return error.InvalidPort;

        const owned_conninfo = if (args.len > 2) null else blk: {
            const conninfo = environment.get("DATABASE_URL") orelse return error.DatabaseUrlMissing;
            break :blk try init.gpa.dupe(u8, conninfo);
        };
        return .{
            .allocator = init.gpa,
            .port = port,
            .conninfo = if (args.len > 2) args[2] else owned_conninfo.?,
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
