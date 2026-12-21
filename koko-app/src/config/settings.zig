const std = @import("std");
const w = @import("kokow");

pub const Settings = struct {
    allocator: std.mem.Allocator,
    host: []const u8,
    port: u16,
    storage_path: []u8,
    environment: []const u8,
    bearer: ?w.env.Secret = null,
    owns_names: bool = false,

    pub fn load(init: std.process.Init) !Settings {
        var env = try w.env.Environment.loadDefault(init.gpa, init.io, init.minimal.environ);
        defer env.deinit();
        const args = try init.minimal.args.toSlice(init.arena.allocator());
        const audit_prune = args.len > 1 and std.mem.eql(u8, args[1], "audit-prune");
        const maintenance = audit_prune;
        const port = if (args.len > 1 and !maintenance) try parsePort(args[1]) else try parsePort(env.get("KOKOW_PORT") orelse "8080");
        const host = try init.gpa.dupe(u8, env.get("KOKOW_HOST") orelse "127.0.0.1");
        errdefer init.gpa.free(host);
        const environment = try init.gpa.dupe(u8, env.get("KOKOW_ENV") orelse "development");
        errdefer init.gpa.free(environment);
        var bearer = try env.secret(init.gpa, init.io, "KOKOW_APP_BEARER", 64);
        errdefer if (bearer) |*secret| secret.deinit();
        const storage_path = try init.gpa.dupe(u8, env.get("KOKOW_STORAGE_PATH") orelse "data/koko-app");
        errdefer init.gpa.free(storage_path);
        if (std.mem.eql(u8, environment, "production") and !maintenance) {
            if (bearer == null) return error.BearerRequiredInProduction;
        }
        return .{
            .allocator = init.gpa,
            .host = host,
            .port = port,
            .storage_path = storage_path,
            .environment = environment,
            .bearer = bearer,
            .owns_names = true,
        };
    }

    pub fn deinit(self: *Settings) void {
        if (self.bearer) |*secret| secret.deinit();
        self.allocator.free(self.storage_path);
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

    fn parseBool(value: []const u8) !bool {
        if (std.mem.eql(u8, value, "1") or std.ascii.eqlIgnoreCase(value, "true") or std.ascii.eqlIgnoreCase(value, "yes")) return true;
        if (std.mem.eql(u8, value, "0") or std.ascii.eqlIgnoreCase(value, "false") or std.ascii.eqlIgnoreCase(value, "no")) return false;
        return error.InvalidBoolean;
    }
};

test "settings reject port zero" {
    try std.testing.expectError(error.InvalidPort, Settings.parsePort("0"));
}

test "settings parse boolean aliases and reject unknown values" {
    try std.testing.expect(try Settings.parseBool("true"));
    try std.testing.expect(!(try Settings.parseBool("0")));
    try std.testing.expectError(error.InvalidBoolean, Settings.parseBool("maybe"));
}
