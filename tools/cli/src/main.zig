//! KokoW developer CLI. This executable is build-time tooling only; it is not
//! imported by the native framework runtime.
const std = @import("std");

const Template = struct {
    path: []const u8,
    contents: []const u8,
};

const minimal = [_]Template{
    .{ .path = ".gitignore", .contents = @embedFile("templates/project/common/gitignore") },
    .{ .path = "src/config.zig", .contents = @embedFile("templates/project/minimal/src/config.zig") },
    .{ .path = "src/app.zig", .contents = @embedFile("templates/project/minimal/src/app.zig") },
    .{ .path = "src/routes/health.zig", .contents = @embedFile("templates/project/minimal/src/routes/health.zig") },
    .{ .path = "src/tests/routes.zig", .contents = @embedFile("templates/project/minimal/src/tests/routes.zig") },
    .{ .path = "build.zig", .contents = @embedFile("templates/project/minimal/build.zig") },
    .{ .path = "build.zig.zon", .contents = @embedFile("templates/project/minimal/build.zig.zon") },
    .{ .path = "src/main.zig", .contents = @embedFile("templates/project/minimal/src/main.zig") },
    .{ .path = "contracts/health.idl", .contents = @embedFile("templates/project/common/health.idl") },
    .{ .path = "contracts/health.http.json", .contents = @embedFile("templates/project/common/health.http.json") },
    .{ .path = "README.md", .contents = @embedFile("templates/project/minimal/README.md") },
};

const api = [_]Template{
    .{ .path = ".gitignore", .contents = @embedFile("templates/project/common/gitignore") },
    .{ .path = "src/config.zig", .contents = @embedFile("templates/project/api/src/config.zig") },
    .{ .path = "src/app.zig", .contents = @embedFile("templates/project/api/src/app.zig") },
    .{ .path = "src/routes/health.zig", .contents = @embedFile("templates/project/api/src/routes/health.zig") },
    .{ .path = "src/routes/openapi.zig", .contents = @embedFile("templates/project/api/src/routes/openapi.zig") },
    .{ .path = "src/tests/routes.zig", .contents = @embedFile("templates/project/api/src/tests/routes.zig") },
    .{ .path = "src/routes/greeting.zig", .contents = @embedFile("templates/project/api/src/routes/greeting.zig") },
    .{ .path = "build.zig", .contents = @embedFile("templates/project/api/build.zig") },
    .{ .path = "build.zig.zon", .contents = @embedFile("templates/project/api/build.zig.zon") },
    .{ .path = "src/main.zig", .contents = @embedFile("templates/project/api/src/main.zig") },
    .{ .path = "generated/health.openapi.json", .contents = @embedFile("templates/project/api/generated/health.openapi.json") },
    .{ .path = "generated/health.ts", .contents = @embedFile("templates/project/fullstack/generated/health.ts") },
    .{ .path = "contracts/health.idl", .contents = @embedFile("templates/project/common/health.idl") },
    .{ .path = "contracts/health.http.json", .contents = @embedFile("templates/project/common/health.http.json") },
    .{ .path = ".env.example", .contents = @embedFile("templates/project/common/env.example") },
    .{ .path = "README.md", .contents = @embedFile("templates/project/api/README.md") },
};

const fullstack = [_]Template{
    .{ .path = ".gitignore", .contents = @embedFile("templates/project/common/gitignore") },
    .{ .path = "src/config.zig", .contents = @embedFile("templates/project/fullstack/src/config.zig") },
    .{ .path = "src/app.zig", .contents = @embedFile("templates/project/fullstack/src/app.zig") },
    .{ .path = "src/routes/health.zig", .contents = @embedFile("templates/project/fullstack/src/routes/health.zig") },
    .{ .path = "src/tests/routes.zig", .contents = @embedFile("templates/project/fullstack/src/tests/routes.zig") },
    .{ .path = "build.zig", .contents = @embedFile("templates/project/fullstack/build.zig") },
    .{ .path = "build.zig.zon", .contents = @embedFile("templates/project/fullstack/build.zig.zon") },
    .{ .path = "src/main.zig", .contents = @embedFile("templates/project/fullstack/src/main.zig") },
    .{ .path = "generated/health.ts", .contents = @embedFile("templates/project/fullstack/generated/health.ts") },
    .{ .path = "frontend/src/client.ts", .contents = @embedFile("templates/project/fullstack/frontend/src/client.ts") },
    .{ .path = "contracts/health.idl", .contents = @embedFile("templates/project/common/health.idl") },
    .{ .path = "contracts/health.http.json", .contents = @embedFile("templates/project/common/health.http.json") },
    .{ .path = "README.md", .contents = @embedFile("templates/project/fullstack/README.md") },
};

const ProjectCommand = enum { build_cmd, test_cmd, generate_cmd };
const cli_version = "0.1.0-dev";
const pinned_framework = "https://github.com/ivanUri/kokoW#2e1c9f477dc42ccd02bc074f29bf187f9801902e";
const pinned_framework_hash = "kokow-0.1.0-dev-nE0ulo0-CQC4wTH0hmsJ1tYDmIVCcrFk1keLi6LHRav1";

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();
    const args = try init.minimal.args.toSlice(allocator);
    if (args.len < 2) return usage();
    if (std.mem.eql(u8, args[1], "--help") or std.mem.eql(u8, args[1], "-h")) return printHelp();
    if (std.mem.eql(u8, args[1], "--version") or std.mem.eql(u8, args[1], "-V")) {
        std.debug.print("kokow {s}\n", .{cli_version});
        return;
    }

    if (std.mem.eql(u8, args[1], "new")) {
        return newProject(init.io, allocator, args[2..]);
    }
    if (std.mem.eql(u8, args[1], "dev")) {
        return dev(init.io, allocator, args[2..]);
    }
    if (std.mem.eql(u8, args[1], "build")) {
        return runProjectCommand(init.io, allocator, .build_cmd, args[2..]);
    }
    if (std.mem.eql(u8, args[1], "test")) {
        return runProjectCommand(init.io, allocator, .test_cmd, args[2..]);
    }
    if (std.mem.eql(u8, args[1], "generate")) {
        return runProjectCommand(init.io, allocator, .generate_cmd, args[2..]);
    }
    return usage();
}

fn usage() !void {
    printHelp();
    return error.InvalidArguments;
}

fn printHelp() void {
    std.debug.print(
        "KokoW native CLI {s}\n\nUsage:\n  kokow new <name> [--template minimal|api|fullstack] [--framework-path PATH]\n  kokow dev\n  kokow build [zig build options]\n  kokow test [zig build options]\n  kokow generate [zig build options]\n  kokow --help\n  kokow --version\n",
        .{cli_version},
    );
}

fn newProject(io: std.Io, allocator: std.mem.Allocator, args: []const []const u8) !void {
    if (args.len == 0 or args[0].len == 0) return usage();
    const name = args[0];
    if (!validProjectName(name)) return error.InvalidProjectName;
    var template_name: []const u8 = "minimal";
    var framework_path: ?[]const u8 = null;
    var index: usize = 1;
    while (index < args.len) : (index += 1) {
        if (std.mem.eql(u8, args[index], "--template")) {
            index += 1;
            if (index >= args.len) return usage();
            template_name = args[index];
        } else if (std.mem.eql(u8, args[index], "--framework-path")) {
            index += 1;
            if (index >= args.len) return usage();
            framework_path = args[index];
        } else return usage();
    }

    const templates: []const Template = if (std.mem.eql(u8, template_name, "minimal")) &minimal else if (std.mem.eql(u8, template_name, "api")) &api else if (std.mem.eql(u8, template_name, "fullstack")) &fullstack else return error.UnknownTemplate;
    const normalized_framework_path: ?[]u8 = if (framework_path) |path| try localDependencyPath(io, allocator, name, path) else null;
    defer if (normalized_framework_path) |path| allocator.free(path);
    const cwd = std.Io.Dir.cwd();
    cwd.access(io, name, .{}) catch |err| switch (err) {
        error.FileNotFound => {},
        else => return err,
    };
    if (cwd.access(io, name, .{})) |_| return error.ProjectAlreadyExists else |_| {}
    try cwd.createDirPath(io, name);

    for (templates) |template| {
        const output_path = try std.fs.path.join(allocator, &.{ name, template.path });
        defer allocator.free(output_path);
        if (std.fs.path.dirname(output_path)) |parent| try cwd.createDirPath(io, parent);
        const file = try cwd.createFile(io, output_path, .{ .exclusive = true });
        defer file.close(io);
        var dependency: []const u8 = undefined;
        var owned_dependency: ?[]u8 = null;
        defer if (owned_dependency) |value| allocator.free(value);
        if (framework_path) |path| {
            _ = path;
            owned_dependency = try std.fmt.allocPrint(allocator, ".path = \"{s}\"", .{normalized_framework_path.?});
            dependency = owned_dependency.?;
        } else {
            dependency = try std.fmt.allocPrint(allocator, ".url = \"git+{s}\", .hash = \"{s}\"", .{ pinned_framework, pinned_framework_hash });
            owned_dependency = @constCast(dependency);
        }
        const dependency_contents = try std.mem.replaceOwned(u8, allocator, template.contents, "__KOKOW_DEPENDENCY__", dependency);
        defer allocator.free(dependency_contents);
        try file.writeStreamingAll(io, dependency_contents);
    }
    std.debug.print("Created {s} ({s} template).\n\n  cd {s}\n  zig build run\n\nOpen http://127.0.0.1:8080/health. Run zig build test to verify.\n", .{ name, template_name, name });
}

fn localDependencyPath(io: std.Io, allocator: std.mem.Allocator, project_name: []const u8, framework_path: []const u8) ![]u8 {
    var cwd_buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const cwd_len = try std.Io.Dir.cwd().realPath(io, &cwd_buffer);
    const cwd_path = cwd_buffer[0..cwd_len];
    const project_path = try std.fs.path.resolveAlloc(allocator, &.{ cwd_path, project_name });
    defer allocator.free(project_path);
    // URL-to-path helpers commonly leave a trailing separator. On Windows a
    // drive-qualified path with that separator can be interpreted as a
    // drive-relative path by the path resolver, which would leak an absolute
    // dependency path into build.zig.zon. Trim only redundant terminal
    // separators; the filesystem root itself must remain intact.
    var trimmed_framework_path = framework_path;
    while (trimmed_framework_path.len > 3 and
        (trimmed_framework_path[trimmed_framework_path.len - 1] == '/' or
            trimmed_framework_path[trimmed_framework_path.len - 1] == '\\'))
    {
        trimmed_framework_path = trimmed_framework_path[0 .. trimmed_framework_path.len - 1];
    }
    const framework_absolute = try std.fs.path.resolveAlloc(allocator, &.{ cwd_path, trimmed_framework_path });
    defer allocator.free(framework_absolute);
    const relative_path = try std.fs.path.relativeAlloc(allocator, cwd_path, null, project_path, framework_absolute);
    errdefer allocator.free(relative_path);
    const normalized = try std.mem.replaceOwned(u8, allocator, relative_path, "\\", "/");
    allocator.free(relative_path);
    return if (normalized.len == 0) blk: {
        allocator.free(normalized);
        break :blk try allocator.dupe(u8, ".");
    } else normalized;
}

fn validProjectName(name: []const u8) bool {
    if (name.len == 0 or std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) return false;
    for (name) |byte| {
        if (byte <= 32 or byte == '/' or byte == '\\' or byte == ':' or byte == '"' or byte == '<' or byte == '>' or byte == '|') return false;
    }
    return true;
}

fn runProjectCommand(io: std.Io, allocator: std.mem.Allocator, command: ProjectCommand, extra: []const []const u8) !void {
    var argv: std.ArrayList([]const u8) = .empty;
    defer argv.deinit(allocator);
    try argv.append(allocator, "zig");
    try argv.append(allocator, "build");
    switch (command) {
        .build_cmd => {},
        .test_cmd => try argv.append(allocator, "test"),
        .generate_cmd => try argv.append(allocator, "generate"),
    }
    try argv.appendSlice(allocator, extra);
    return runChild(io, argv.items);
}

fn dev(io: std.Io, allocator: std.mem.Allocator, extra: []const []const u8) !void {
    var argv: std.ArrayList([]const u8) = .empty;
    defer argv.deinit(allocator);
    try argv.append(allocator, "zig");
    try argv.append(allocator, "build");
    try argv.append(allocator, "run");
    try argv.appendSlice(allocator, extra);

    var child = try std.process.spawn(io, .{ .argv = argv.items });
    const initial = try projectFingerprint(io, allocator);
    var previous = initial;
    while (true) {
        try std.Io.Clock.Duration.sleep(.{
            .clock = .awake,
            .raw = .{ .nanoseconds = 500 * std.time.ns_per_ms },
        }, io);
        const current = try projectFingerprint(io, allocator);
        if (current != previous) {
            child.kill(io);
            std.debug.print("source changed; rebuilding and restarting\n", .{});
            previous = current;
            child = try std.process.spawn(io, .{ .argv = argv.items });
        }
    }
}

fn projectFingerprint(io: std.Io, allocator: std.mem.Allocator) !u64 {
    var walker = try std.Io.Dir.cwd().walk(allocator);
    defer walker.deinit();
    var hash: u64 = 0;
    while (try walker.next(io)) |entry| {
        if (entry.kind != .file) continue;
        if (!isWatched(entry.path)) continue;
        const stat = try entry.dir.statFile(io, entry.basename, .{});
        hash = std.hash.Wyhash.hash(hash, entry.path);
        hash = std.hash.Wyhash.hash(hash, std.mem.asBytes(&stat.mtime));
        hash +%= @as(u64, @intCast(stat.size));
    }
    return hash;
}

fn isWatched(path: []const u8) bool {
    return std.mem.eql(u8, path, "build.zig") or std.mem.eql(u8, path, "build.zig.zon") or
        std.mem.startsWith(u8, path, "src\\") or std.mem.startsWith(u8, path, "src/") or
        std.mem.endsWith(u8, path, ".idl") or std.mem.endsWith(u8, path, ".json");
}

fn runChild(io: std.Io, argv: []const []const u8) !void {
    var child = try std.process.spawn(io, .{ .argv = argv });
    const term = try child.wait(io);
    switch (term) {
        .exited => |code| if (code != 0) return error.ChildProcessFailed,
        else => return error.ChildProcessFailed,
    }
}
