const std = @import("std");
const w = @import("kokow");

pub const Settings = struct {
    allocator: std.mem.Allocator,
    host: []const u8,
    port: u16,
    database_url: ?[]u8,
    storage_path: ?[]u8 = null,
    environment: []const u8,
    bearer: ?w.env.Secret = null,
    seed_enabled: bool = false,
    auto_migrate: bool = true,
    migration_only: bool = false,
    owns_names: bool = false,

    pub fn load(init: std.process.Init) !Settings {
        var env = try w.env.Environment.loadDefault(init.gpa, init.io, init.minimal.environ);
        defer env.deinit();
        const args = try init.minimal.args.toSlice(init.arena.allocator());
        const audit_prune = args.len > 1 and std.mem.eql(u8, args[1], "audit-prune");
        const command_migrate = args.len > 1 and std.mem.eql(u8, args[1], "migrate");
        const migration_only_env = parseBool(env.get("KOKOW_MIGRATE_ONLY") orelse "0") catch return error.InvalidMigrationOnlySetting;
        const migration_only = command_migrate or migration_only_env;
        const maintenance = audit_prune or migration_only;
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
        const auto_migrate = if (env.get("KOKOW_AUTO_MIGRATE")) |value|
            parseBool(value) catch return error.InvalidAutoMigrateSetting
        else
            !std.mem.eql(u8, environment, "production");
        var bearer = try env.secret(init.gpa, init.io, "KOKOW_APP_BEARER", 64);
        errdefer if (bearer) |*secret| secret.deinit();
        const database_url = if (env.get("DATABASE_URL")) |value| try init.gpa.dupe(u8, value) else null;
        errdefer if (database_url) |value| {
            std.crypto.secureZero(u8, value);
            init.gpa.free(value);
        };
        const storage_path = try init.gpa.dupe(u8, env.get("KOKOW_STORAGE_PATH") orelse "data/kokowatch");
        errdefer init.gpa.free(storage_path);
        if (std.mem.eql(u8, environment, "production") and !maintenance) {
            if (database_url == null or database_url.?.len == 0) return error.DatabaseUrlRequiredInProduction;
            if (bearer == null) return error.BearerRequiredInProduction;
        }
        return .{
            .allocator = init.gpa,
            .host = host,
            .port = port,
            .database_url = database_url,
            .storage_path = storage_path,
            .environment = environment,
            .bearer = bearer,
            .seed_enabled = seed_enabled,
            .auto_migrate = auto_migrate,
            .migration_only = migration_only,
            .owns_names = true,
        };
    }

    pub fn deinit(self: *Settings) void {
        if (self.bearer) |*secret| secret.deinit();
        if (self.database_url) |value| {
            std.crypto.secureZero(u8, value);
            self.allocator.free(value);
        }
        if (self.storage_path) |value| self.allocator.free(value);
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
