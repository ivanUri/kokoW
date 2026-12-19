const std = @import("std");
const w = @import("kokow");

pub const Settings = struct {
    allocator: std.mem.Allocator,
    host: []const u8,
    port: u16,
    database_url: ?[]u8,
    environment: []const u8,

    pub fn load(init: std.process.Init) !Settings {
        var env = try w.env.Environment.loadDefault(init.gpa, init.io, init.minimal.environ);
        defer env.deinit();
        const args = try init.minimal.args.toSlice(init.arena.allocator());
        const port = if (args.len > 1) try parsePort(args[1]) else try parsePort(env.get("KOKOW_PORT") orelse "8080");
        const database_url = if (env.get("DATABASE_URL")) |value| try init.gpa.dupe(u8, value) else null;
        return .{
            .allocator = init.gpa,
            .host = env.get("KOKOW_HOST") orelse "127.0.0.1",
            .port = port,
            .database_url = database_url,
            .environment = env.get("KOKOW_ENV") orelse "development",
        };
    }

    pub fn deinit(self: *Settings) void {
        if (self.database_url) |value| self.allocator.free(value);
        self.* = undefined;
    }

    fn parsePort(value: []const u8) !u16 {
        const port = try std.fmt.parseInt(u16, value, 10);
        if (port == 0) return error.InvalidPort;
        return port;
    }
};

test "settings reject port zero" {
    try std.testing.expectError(error.InvalidPort, Settings.parsePort("0"));
}
