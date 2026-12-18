//! KokoW developer CLI. This executable is build-time tooling only; it is not
//! imported by the native framework runtime.
const std = @import("std");

const Template = struct {
    path: []const u8,
    contents: []const u8,
};

const minimal = [_]Template{
    .{ .path = "build.zig", .contents = @embedFile("../../templates/project/minimal/build.zig") },
    .{ .path = "build.zig.zon", .contents = @embedFile("../../templates/project/minimal/build.zig.zon") },
    .{ .path = "src/main.zig", .contents = @embedFile("../../templates/project/minimal/src/main.zig") },
    .{ .path = "README.md", .contents = @embedFile("../../templates/project/minimal/README.md") },
};

const api = [_]Template{
    .{ .path = "build.zig", .contents = @embedFile("../../templates/project/api/build.zig") },
    .{ .path = "build.zig.zon", .contents = @embedFile("../../templates/project/api/build.zig.zon") },
    .{ .path = "src/main.zig", .contents = @embedFile("../../templates/project/api/src/main.zig") },
    .{ .path = "README.md", .contents = @embedFile("../../templates/project/api/README.md") },
};

const fullstack = [_]Template{
    .{ .path = "build.zig", .contents = @embedFile("../../templates/project/fullstack/build.zig") },
    .{ .path = "build.zig.zon", .contents = @embedFile("../../templates/project/fullstack/build.zig.zon") },
    .{ .path = "src/main.zig", .contents = @embedFile("../../templates/project/fullstack/src/main.zig") },
    .{ .path = "frontend/src/client.ts", .contents = @embedFile("../../templates/project/fullstack/frontend/src/client.ts") },
    .{ .path = "README.md", .contents = @embedFile("../../templates/project/fullstack/README.md") },
};

const ProjectCommand = enum { build, test, generate };

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();
    const args = try init.minimal.args.toSlice(allocator);
    if (args.len < 2) return usage();

    if (std.mem.eql(u8, args[1], "new")) {
        return newProject(allocator, args[2..]);
    }
    if (std.mem.eql(u8, args[1], "dev")) {
        return dev(allocator, args[2..]);
    }
    if (std.mem.eql(u8, args[1], "build")) {
        return runProjectCommand(allocator, .build, args[2..]);
    }
    if (std.mem.eql(u8, args[1], "test")) {
        return runProjectCommand(allocator, .test, args[2..]);
    }
    if (std.mem.eql(u8, args[1], "generate")) {
        return runProjectCommand(allocator, .generate, args[2..]);
    }
    return usage();
}

fn usage() !void {
    std.debug.print(
        "KokoW native CLI\n\nUsage:\n  kokow new <name> [--template minimal|api|fullstack] [--framework-path PATH]\n  kokow dev\n  kokow build [zig build options]\n  kokow test [zig build options]\n  kokow generate [zig build options]\n",
        .{},
    );
    return error.InvalidArguments;
}

fn newProject(allocator: std.mem.Allocator, args: []const []const u8) !void {
    if (args.len == 0 or args[0].len == 0) return usage();
    const name = args[0];
    var template_name: []const u8 = "minimal";
    var framework_path: []const u8 = "..";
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
    const cwd = std.fs.cwd();
    cwd.access(name, .{}) catch |err| switch (err) {
        error.FileNotFound => {},
        else => return err,
    };
    if (cwd.access(name, .{})) |_| return error.ProjectAlreadyExists else |_| {}
    try cwd.makePath(name);

    for (templates) |template| {
        const output_path = try std.fs.path.join(allocator, &.{ name, template.path });
        defer allocator.free(output_path);
        if (std.fs.path.dirname(output_path)) |parent| try cwd.makePath(parent);
        const file = try cwd.createFile(output_path, .{ .exclusive = true });
        defer file.close();
        const contents = try std.mem.replaceOwned(u8, allocator, template.contents, "__KOKOW_PATH__", framework_path);
        defer allocator.free(contents);
        try file.writeAll(contents);
    }
    std.debug.print("Created {s} ({s} template).\n", .{ name, template_name });
}

fn runProjectCommand(allocator: std.mem.Allocator, command: ProjectCommand, extra: []const []const u8) !void {
    var argv: std.ArrayList([]const u8) = .empty;
    defer argv.deinit(allocator);
    try argv.append(allocator, "zig");
    try argv.append(allocator, "build");
    switch (command) {
        .build => {},
        .test => try argv.append(allocator, "test"),
        .generate => try argv.append(allocator, "generate"),
    }
    try argv.appendSlice(allocator, extra);
    return runChild(allocator, argv.items);
}

fn dev(allocator: std.mem.Allocator, extra: []const []const u8) !void {
    var argv: std.ArrayList([]const u8) = .empty;
    defer argv.deinit(allocator);
    try argv.append(allocator, "zig");
    try argv.append(allocator, "build");
    try argv.append(allocator, "run");
    try argv.appendSlice(allocator, extra);

    var child = std.process.Child.init(argv.items, allocator);
    child.stdin_behavior = .Inherit;
    child.stdout_behavior = .Inherit;
    child.stderr_behavior = .Inherit;
    try child.spawn();
    const initial = try projectFingerprint(allocator);
    var previous = initial;
    while (true) {
        std.Thread.sleep(500 * std.time.ns_per_ms);
        const current = try projectFingerprint(allocator);
        if (current != previous) {
            _ = child.kill() catch {};
            _ = child.wait() catch {};
            std.debug.print("source changed; rebuilding and restarting\n", .{});
            previous = current;
            try child.spawn();
        }
    }
}

fn projectFingerprint(allocator: std.mem.Allocator) !u64 {
    var walker = try std.fs.cwd().walk(allocator);
    defer walker.deinit();
    var hash: u64 = 0;
    while (try walker.next()) |entry| {
        if (entry.kind != .file) continue;
        if (!isWatched(entry.path)) continue;
        const stat = try entry.dir.statFile(entry.basename);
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

fn runChild(allocator: std.mem.Allocator, argv: []const []const u8) !void {
    var child = std.process.Child.init(argv, allocator);
    child.stdin_behavior = .Inherit;
    child.stdout_behavior = .Inherit;
    child.stderr_behavior = .Inherit;
    try child.spawn();
    const term = try child.wait();
    switch (term) {
        .Exited => |code| if (code != 0) return error.ChildProcessFailed,
        else => return error.ChildProcessFailed,
    }
}
