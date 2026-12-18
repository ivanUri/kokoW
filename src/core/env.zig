//! Small, dependency-free dotenv loader for application configuration.
//!
//! The process environment is loaded first. Values from `.env` fill missing
//! keys only, so deployment-provided variables always take precedence over a
//! local file. The loader intentionally does not mutate the process environment.
const std = @import("std");

const max_file_bytes = 64 * 1024;

pub const Environment = struct {
    values: std.process.Environ.Map,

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

    pub fn require(self: *const Environment, key: []const u8) ![]const u8 {
        return self.get(key) orelse error.EnvironmentVariableMissing;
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
