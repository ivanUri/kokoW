const std = @import("std");
const w = @import("kokow");

pub const Settings = struct {
    allocator: std.mem.Allocator,
    host: []const u8,
    port: u16,
    database_url: ?[]u8,
    environment: []const u8,
    bearer: ?w.env.Secret = null,
    seed_enabled: bool = false,
    owns_names: bool = false,

    pub fn load(init: std.process.Init) !Settings {
        var env = try w.env.Environment.loadDefault(init.gpa, init.io, init.minimal.environ);
        defer env.deinit();
        const args = try init.minimal.args.toSlice(init.arena.allocator());
        const maintenance = args.len > 1 and std.mem.eql(u8, args[1], "audit-prune");
        const port = if (args.len > 1 and !maintenance) try parsePort(args[1]) else try parsePort(env.get("KOKOW_PORT") orelse "8080");
        const host = try init.gpa.dupe(u8, env.get("KOKOW_HOST") orelse "127.0.0.1");
        errdefer init.gpa.free(host);
        const environment = try init.gpa.dupe(u8, env.get("KOKOW_ENV") orelse "development");
        errdefer init.gpa.free(environment);
        const seed_enabled = if (env.get("KOKOW_SEED")) |seed|
            if (std.mem.eql(u8, seed, "1")) true else if (std.mem.eql(u8, seed, "0")) false else return error.InvalidSeedSetting
        else
            false;
        if (seed_enabled and !std.mem.eql(u8, environment, "development")) return error.SeedRequiresDevelopment;
        var bearer = try env.secret(init.gpa, init.io, "KOKOW_APP_BEARER", 64);
        errdefer if (bearer) |*secret| secret.deinit();
        const database_url = if (env.get("DATABASE_URL")) |value| try init.gpa.dupe(u8, value) else null;
        return .{
            .allocator = init.gpa,
            .host = host,
            .port = port,
            .database_url = database_url,
            .environment = environment,
            .bearer = bearer,
            .seed_enabled = seed_enabled,
            .owns_names = true,
        };
    }

    pub fn deinit(self: *Settings) void {
        if (self.bearer) |*secret| secret.deinit();
        if (self.database_url) |value| {
            std.crypto.secureZero(u8, value);
            self.allocator.free(value);
        }
        if (self.owns_names) {
            self.allocator.free(self.host);
            self.allocator.free(self.environment);
        }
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
