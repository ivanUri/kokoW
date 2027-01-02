//! Small, dependency-free dotenv loader for application configuration.
//!
//! The process environment is loaded first. Values from `.env` fill missing
//! keys only, so deployment-provided variables always take precedence over a
//! local file. The loader intentionally does not mutate the process environment.
const std = @import("std");
const validation = @import("../http/validation.zig");

const max_file_bytes = 64 * 1024;

pub const Environment = struct {
    values: std.process.Environ.Map,

    /// Production mode: process environment only, never a local dotenv file.
    pub fn loadProcess(allocator: std.mem.Allocator, environ: std.process.Environ) !Environment {
        return .{ .values = try environ.createMap(allocator) };
    }

    pub fn loadDefault(allocator: std.mem.Allocator, io: std.Io, environ: std.process.Environ) !Environment {
        return load(allocator, io, environ, ".env");
    }

    pub fn load(
        allocator: std.mem.Allocator,
        io: std.Io,
        environ: std.process.Environ,
        path: []const u8,
    ) !Environment {
        return loadFromDirectory(allocator, io, environ, std.Io.Dir.cwd(), path);
    }

    pub fn loadFromDirectory(
        allocator: std.mem.Allocator,
        io: std.Io,
        environ: std.process.Environ,
        directory: std.Io.Dir,
        path: []const u8,
    ) !Environment {
        var values = try environ.createMap(allocator);
        errdefer values.deinit();

        const file = directory.openFile(io, path, .{}) catch |err| switch (err) {
            error.FileNotFound => return .{ .values = values },
            else => return err,
        };
        defer file.close(io);

        var storage: [4096]u8 = undefined;
        var reader = file.reader(io, &storage);
        const contents = try reader.interface.readAllocShort(allocator, max_file_bytes + 1);
        defer allocator.free(contents);
        if (contents.len > max_file_bytes) return error.EnvFileTooLarge;
        try parse(&values, contents);
        return .{ .values = values };
    }

    pub fn deinit(self: *Environment) void {
        self.values.deinit();
        self.* = undefined;
    }

    pub fn get(self: *const Environment, key: []const u8) ?[]const u8 {
        return self.values.get(key);
    }

    /// Fills `T` from variables named after its fields in upper case:
    /// `database_url` is `DATABASE_URL`. Fields with a default or an optional
    /// type may be unset, and `T.rules` apply. A problem is logged with the
    /// variable name, never its value. Strings borrow from this environment.
    pub fn parseInto(self: *const Environment, comptime T: type) error{InvalidEnvironment}!T {
        const info = @typeInfo(T).@"struct";
        var out: T = undefined;
        inline for (info.field_names, info.field_types, info.field_attrs) |name, Field, attributes| {
            const key = comptime upper(name);
            if (self.get(&key)) |text| {
                @field(out, name) = validation.parseText(Field, text) orelse return invalid(&key, "type");
            } else if (attributes.default_value_ptr) |default| {
                @field(out, name) = @as(*const Field, @ptrCast(@alignCast(default))).*;
            } else if (@typeInfo(Field) == .optional) {
                @field(out, name) = null;
            } else return invalid(&key, "required");
        }
        if (validation.check(T, out)) |violation| return invalid(violation.field, violation.rule);
        return out;
    }

    fn invalid(name: []const u8, rule: []const u8) error{InvalidEnvironment} {
        std.log.warn("environment: {s} breaks rule '{s}'", .{ name, rule });
        return error.InvalidEnvironment;
    }

    fn upper(comptime name: []const u8) [name.len]u8 {
        var out: [name.len]u8 = undefined;
        _ = std.ascii.upperString(&out, name);
        return out;
    }

    pub fn require(self: *const Environment, key: []const u8) ![]const u8 {
        return self.get(key) orelse error.EnvironmentVariableMissing;
    }
    /// Read either KEY or KEY_FILE (not both). Paths are trusted deployment
    /// configuration, never derived from requests. Secret errors carry no
    /// paths or values and this owned copy is wiped on deinit.
    pub fn secret(self: *const Environment, allocator: std.mem.Allocator, io: std.Io, key: []const u8, max_bytes: usize) !?Secret {
        if (max_bytes == 0 or max_bytes > max_file_bytes) return error.InvalidSecretLimit;
        const file_key = try std.fmt.allocPrint(allocator, "{s}_FILE", .{key});
        defer allocator.free(file_key);
        const direct = self.get(key);
        const path = self.get(file_key);
        if (direct != null and path != null) return error.AmbiguousSecretSource;
        if (direct) |value| return try Secret.copy(allocator, value, max_bytes);
        const filename = path orelse return null;
        const file = std.Io.Dir.cwd().openFile(io, filename, .{}) catch return error.SecretFileUnavailable;
        defer file.close(io);
        const stat = file.stat(io) catch return error.SecretFileUnavailable;
        if (stat.kind != .file) return error.SecretFileUnavailable;
        if (stat.size > max_bytes + 2) return error.SecretTooLarge;
        var buffer: [4096]u8 = undefined;
        var reader = file.reader(io, &buffer);
        const raw = reader.interface.readAllocShort(allocator, max_bytes + 3) catch return error.SecretFileUnavailable;
        defer {
            std.crypto.secureZero(u8, raw);
            allocator.free(raw);
            std.crypto.secureZero(u8, &buffer);
        }
        var value: []const u8 = raw;
        if (std.mem.endsWith(u8, value, "\n")) {
            value = value[0 .. value.len - 1];
            if (std.mem.endsWith(u8, value, "\r")) value = value[0 .. value.len - 1];
        }
        return try Secret.copy(allocator, value, max_bytes);
    }
};

pub const Secret = struct {
    allocator: std.mem.Allocator,
    bytes: []u8,

    fn copy(allocator: std.mem.Allocator, value: []const u8, max_bytes: usize) !Secret {
        if (value.len == 0 or std.mem.findScalar(u8, value, 0) != null) return error.InvalidSecret;
        if (value.len > max_bytes) return error.SecretTooLarge;
        return .{ .allocator = allocator, .bytes = try allocator.dupe(u8, value) };
    }

    pub fn deinit(self: *Secret) void {
        std.crypto.secureZero(u8, self.bytes);
        self.allocator.free(self.bytes);
        self.* = undefined;
    }
};

pub fn parse(values: *std.process.Environ.Map, contents: []const u8) !void {
    var lines = std.mem.splitScalar(u8, contents, '\n');
    while (lines.next()) |raw_line| {
        var line = std.mem.trim(u8, raw_line, " \t\r");
        if (line.len == 0 or line[0] == '#') continue;
        if (std.mem.startsWith(u8, line, "export ")) line = std.mem.trim(u8, line[7..], " \t");

        const equal = std.mem.indexOfScalar(u8, line, '=') orelse return error.InvalidEnvLine;
        const key = std.mem.trim(u8, line[0..equal], " \t");
        if (!std.process.Environ.Map.validateKeyForPut(key)) return error.InvalidEnvKey;
        if (values.contains(key)) continue;

        const value = try parseValue(line[equal + 1 ..]);
        try values.put(key, value);
    }
}

fn parseValue(raw: []const u8) ![]const u8 {
    var value = std.mem.trim(u8, raw, " \t\r");
    if (std.mem.indexOf(u8, value, " #")) |comment| value = std.mem.trim(u8, value[0..comment], " \t");
    if (value.len == 0) return value;
    if (value[0] != '\'' and value[0] != '"') return value;
    if (value.len < 2 or value[value.len - 1] != value[0]) return error.UnterminatedEnvQuote;
    return value[1 .. value.len - 1];
}

test "dotenv parser supports comments quotes and process precedence" {
    var values = std.process.Environ.Map.init(std.testing.allocator);
    defer values.deinit();
    try values.put("FROM_PROCESS", "process");
    try parse(
        &values,
        "# comment\nFROM_PROCESS=file\nPLAIN=value\nQUOTED=\"hello world\"\nexport MODE=development\n",
    );
    try std.testing.expectEqualStrings("process", values.get("FROM_PROCESS").?);
    try std.testing.expectEqualStrings("value", values.get("PLAIN").?);
    try std.testing.expectEqualStrings("hello world", values.get("QUOTED").?);
    try std.testing.expectEqualStrings("development", values.get("MODE").?);
}

test "environment fills a typed struct" {
    var environment = Environment{ .values = std.process.Environ.Map.init(std.testing.allocator) };
    defer environment.deinit();
    const Settings = struct {
        database_url: []const u8,
        port: u16 = 8080,
        debug: ?bool,
    };
    try std.testing.expectError(error.InvalidEnvironment, environment.parseInto(Settings));
    try environment.values.put("DATABASE_URL", "postgresql://localhost/app");
    const defaults = try environment.parseInto(Settings);
    try std.testing.expectEqual(8080, defaults.port);
    try std.testing.expectEqual(null, defaults.debug);
    try environment.values.put("PORT", "90000");
    try std.testing.expectError(error.InvalidEnvironment, environment.parseInto(Settings));
}

test "dotenv parser rejects malformed lines" {
    var values = std.process.Environ.Map.init(std.testing.allocator);
    defer values.deinit();
    try std.testing.expectError(error.InvalidEnvLine, parse(&values, "NOT_A_PAIR\n"));
    try std.testing.expectError(error.UnterminatedEnvQuote, parse(&values, "VALUE=\"unterminated\n"));
}

test "environment loads an optional dotenv file" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "test.env",
        .data = "FROM_FILE=loaded\nQUOTED='value with spaces'\n",
    });

    var environment = try Environment.loadFromDirectory(
        std.testing.allocator,
        std.testing.io,
        std.process.Environ.empty,
        tmp.dir,
        "test.env",
    );
    defer environment.deinit();
    try std.testing.expectEqualStrings("loaded", (environment.get("FROM_FILE") orelse return error.TestExpectedEqual));
    try std.testing.expectEqualStrings("value with spaces", (environment.get("QUOTED") orelse return error.TestExpectedEqual));
}

test "secret source is explicit, bounded and strips only a terminal file newline" {
    const mapping = std.process.Environ.Map.init(std.testing.allocator);
    var environment = Environment{ .values = mapping };
    defer environment.deinit();
    try environment.values.put("SECRET", "  direct  ");
    var direct = (try environment.secret(std.testing.allocator, std.testing.io, "SECRET", 32)).?;
    defer direct.deinit();
    try std.testing.expectEqualStrings("  direct  ", direct.bytes);
    try std.testing.expectError(error.SecretTooLarge, environment.secret(std.testing.allocator, std.testing.io, "SECRET", 2));
    try environment.values.put("SECRET_FILE", "/does-not-need-to-be-opened");
    try std.testing.expectError(error.AmbiguousSecretSource, environment.secret(std.testing.allocator, std.testing.io, "SECRET", 32));
    // Use a trusted absolute test-only path rather than changing process cwd.
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "secret", .data = "  file  \r\n" });
    var path_buffer: [4096]u8 = undefined;
    const path_len = try tmp.dir.realPathFile(std.testing.io, "secret", &path_buffer);
    try environment.values.put("MOUNTED_FILE", path_buffer[0..path_len]);
    var mounted = (try environment.secret(std.testing.allocator, std.testing.io, "MOUNTED", 32)).?;
    defer mounted.deinit();
    try std.testing.expectEqualStrings("  file  ", mounted.bytes);
    try std.testing.expect((try environment.secret(std.testing.allocator, std.testing.io, "MISSING", 32)) == null);
}
