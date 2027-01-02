//! KokoW developer CLI. This executable is build-time tooling only; it is not
//! imported by the native framework runtime.
const std = @import("std");
const dev_process = @import("dev_process.zig");
const listening = @import("listener");

const Template = struct {
    path: []const u8,
    contents: []const u8,
};

/// A new project: the application shell plus a `users` resource generated from
/// the same templates as `kokow generate resource`.
const app_files = [_]Template{
    .{ .path = ".gitignore", .contents = @embedFile("templates/app/gitignore") },
    .{ .path = "README.md", .contents = @embedFile("templates/app/README.md") },
    .{ .path = "build.zig", .contents = @embedFile("templates/app/build.zig") },
    .{ .path = "build.zig.zon", .contents = @embedFile("templates/app/build.zig.zon") },
    .{ .path = "src/main.zig", .contents = @embedFile("templates/app/main.zig") },
    .{ .path = "src/app.zig", .contents = @embedFile("templates/app/app.zig") },
    .{ .path = "src/modules/health/module.zig", .contents = @embedFile("templates/app/health.zig") },
};

const resource_files = [_]Template{
    .{ .path = "module.zig", .contents = @embedFile("templates/resource/module.zig") },
    .{ .path = "controller.zig", .contents = @embedFile("templates/resource/controller.zig") },
    .{ .path = "service.zig", .contents = @embedFile("templates/resource/service.zig") },
};

const marker = "    // kokow:modules";

const database_module = @embedFile("templates/database/module.zig");
/// Lines of the generated build.zig that `generate database` extends.
const dependency_line = "    const kokow = b.dependency(\"kokow\", .{ .target = target, .optimize = optimize });\n";
const install_line = "    b.installArtifact(app);\n";

const ProjectCommand = enum { build_cmd, test_cmd, run_cmd };
const ScaffoldKind = enum { resource, middleware, database };
const cli_version = "0.1.0-dev";
const zig_version = "0.17.1";
/// New projects take whatever this repository holds when they are created.
const framework_url = "git+https://github.com/ivanUri/kokoW";

pub fn main(init: std.process.Init) !void {
    run(init) catch |err| {
        const message = explain(err) orelse return err;
        if (message.len != 0) std.debug.print("kokow: {s}\n", .{message});
        std.process.exit(1);
    };
}

/// Text for the mistakes a user can make. An empty string means the cause was
/// already printed. `null` keeps the error trace, which helps report a defect.
fn explain(err: anyerror) ?[]const u8 {
    return switch (err) {
        error.InvalidArguments, error.ReportedFailure => "",
        error.InvalidProjectName => "invalid project name. Use a single directory name without spaces, path separators or : \" < > |",
        error.ProjectAlreadyExists => "that directory already exists. Pick another name or remove it first.",
        error.CrossVolumeFrameworkPath => "--framework-path must be on the same drive as the new project. Create the project on that drive, or omit the option to use the pinned release.",
        error.FrameworkPathNotFound => "--framework-path does not point to a KokoW checkout (no build.zig.zon there).",
        error.InvalidGeneratorName => "expected a name of lowercase letters, digits and _, starting with a letter. Example: kokow generate resource products (health is taken)",
        error.GeneratedFileAlreadyExists => "that file already exists and was left unchanged.",
        error.ChildProcessFailed => "the command above failed.",
        error.NotAProject => "no build.zig and build.zig.zon here. Run this inside a project, or create one with: kokow new <name>",
        error.ZigUnavailable => "cannot run zig. Install Zig " ++ zig_version ++ " and put it on PATH.",
        error.FetchFailed => "could not download KokoW, so no project was created. Check the network and access to github.com.",
        error.UnrecognizedBuildFile => "build.zig no longer has the generated dependency and install lines, so nothing was created. Add the kokow_postgres import by hand (see the README, PostgreSQL).",
        error.MissingModuleMarker => "src/app.zig has no '// kokow:modules' line, so the module could not be registered. Nothing was created.",
        else => null,
    };
}

fn run(init: std.process.Init) !void {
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
    if (std.mem.eql(u8, args[1], "generate") or std.mem.eql(u8, args[1], "g")) {
        if (args.len < 3) return usage();
        const kind = parseScaffoldKind(args[2]) orelse return usage();
        return generateScaffold(init.io, allocator, kind, args[3..]);
    }
    if (std.mem.eql(u8, args[1], "migrate")) return migrate(init.io, allocator, args[2..]);
    if (std.mem.eql(u8, args[1], "run")) return runProjectCommand(init.io, allocator, .run_cmd, args[2..]);
    if (std.mem.eql(u8, args[1], "doctor")) return doctor(init.io, allocator);
    return usage();
}

fn usage() !void {
    printHelp();
    return error.InvalidArguments;
}

fn printHelp() void {
    std.debug.print(
        \\KokoW CLI {s}
        \\
        \\  kokow new <name> [--framework-path PATH]   create an application
        \\  kokow generate resource <name>             add a module, controller and service
        \\  kokow generate middleware <name>
        \\  kokow generate database                    add PostgreSQL and migrations
        \\  kokow dev [-- app arguments]               run and rebuild on change
        \\  kokow run | build | test [zig build options]
        \\  kokow migrate [down <version>]             apply or undo database migrations
        \\  kokow doctor                               check the toolchain
        \\  kokow --help | --version
        \\
        \\`g` is short for `generate`, `res` for `resource`.
        \\
    , .{cli_version});
}

fn parseScaffoldKind(value: []const u8) ?ScaffoldKind {
    if (std.mem.eql(u8, value, "resource") or std.mem.eql(u8, value, "res")) return .resource;
    if (std.mem.eql(u8, value, "middleware")) return .middleware;
    if (std.mem.eql(u8, value, "database") or std.mem.eql(u8, value, "db")) return .database;
    return null;
}

/// A name becomes a directory, a URL path and part of a Zig type name.
fn validSymbolName(name: []const u8) bool {
    if (name.len == 0 or name.len > 64 or !std.ascii.isLower(name[0])) return false;
    for (name) |byte| if (!(std.ascii.isLower(byte) or std.ascii.isDigit(byte) or byte == '_')) return false;
    // `health` ships with every project.
    return !std.mem.eql(u8, name, "health");
}

/// `order_items` becomes `OrderItems`.
fn typeName(allocator: std.mem.Allocator, name: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    var upper = true;
    for (name) |byte| {
        if (byte == '_') {
            upper = true;
            continue;
        }
        try out.append(allocator, if (upper) std.ascii.toUpper(byte) else byte);
        upper = false;
    }
    return out.toOwnedSlice(allocator);
}

fn writeNew(io: std.Io, dir: std.Io.Dir, path: []const u8, contents: []const u8) !void {
    if (std.fs.path.dirname(path)) |parent| try dir.createDirPath(io, parent);
    const file = dir.createFile(io, path, .{ .exclusive = true }) catch |err| switch (err) {
        error.PathAlreadyExists => return error.GeneratedFileAlreadyExists,
        else => return err,
    };
    defer file.close(io);
    try file.writeStreamingAll(io, contents);
}

/// Writes `src/modules/<name>/` and lists the module in `src/app.zig`.
fn addResource(io: std.Io, allocator: std.mem.Allocator, project: std.Io.Dir, name: []const u8) !void {
    const app = try project.readFileAlloc(io, "src/app.zig", allocator, .limited(1024 * 1024));
    const at = std.mem.find(u8, app, marker) orelse return error.MissingModuleMarker;
    const directory = try std.fmt.allocPrint(allocator, "src/modules/{s}", .{name});
    if (project.access(io, directory, .{})) |_| return error.GeneratedFileAlreadyExists else |err| switch (err) {
        error.FileNotFound => {},
        else => return err,
    }
    const type_name = try typeName(allocator, name);
    for (resource_files) |template| {
        const named = try std.mem.replaceOwned(u8, allocator, template.contents, "__NAME__", name);
        const contents = try std.mem.replaceOwned(u8, allocator, named, "__TYPE__", type_name);
        try writeNew(io, project, try std.fmt.allocPrint(allocator, "{s}/{s}", .{ directory, template.path }), contents);
    }
    const updated = try std.fmt.allocPrint(allocator, "{s}    @import(\"modules/{s}/module.zig\"),\n{s}", .{ app[0..at], name, app[at..] });
    try project.writeFile(io, .{ .sub_path = "src/app.zig", .data = updated });
}

fn replaceOnce(allocator: std.mem.Allocator, text: []const u8, line: []const u8, with: []const u8) ![]u8 {
    const at = std.mem.find(u8, text, line) orelse return error.UnrecognizedBuildFile;
    return std.mem.concat(allocator, u8, &.{ text[0..at], with, text[at + line.len ..] });
}

/// Writes `src/modules/database/`, registers it and links the adapter in
/// `build.zig`. Everything is checked before the first file changes.
fn addDatabase(io: std.Io, allocator: std.mem.Allocator, project: std.Io.Dir) !void {
    const path = "src/modules/database/module.zig";
    if (project.access(io, path, .{})) |_| return error.GeneratedFileAlreadyExists else |err| switch (err) {
        error.FileNotFound => {},
        else => return err,
    }
    const app = try project.readFileAlloc(io, "src/app.zig", allocator, .limited(1024 * 1024));
    const at = std.mem.find(u8, app, marker) orelse return error.MissingModuleMarker;
    const original = try project.readFileAlloc(io, "build.zig", allocator, .limited(1024 * 1024));
    const normalized = try std.mem.replaceOwned(u8, allocator, original, "\r\n", "\n");
    const with_dependency = try replaceOnce(allocator, normalized, dependency_line,
        \\    const postgres_prefix = b.option([]const u8, "postgres-prefix", "PostgreSQL install directory") orelse
        \\        b.graph.environ_map.get("POSTGRES_PREFIX");
        \\    const kokow = b.dependency("kokow", .{ .target = target, .optimize = optimize, .@"with-postgres" = true, .@"postgres-prefix" = postgres_prefix });
        \\
    );
    const build_file = try replaceOnce(allocator, with_dependency, install_line, install_line ++
        "    app.root_module.addImport(\"kokow_postgres\", kokow.module(\"kokow_postgres\"));\n");

    try writeNew(io, project, path, database_module);
    try project.writeFile(io, .{ .sub_path = "build.zig", .data = build_file });
    const updated = try std.fmt.allocPrint(allocator, "{s}    @import(\"modules/database/module.zig\"),\n{s}", .{ app[0..at], app[at..] });
    try project.writeFile(io, .{ .sub_path = "src/app.zig", .data = updated });
}

fn generateScaffold(io: std.Io, allocator: std.mem.Allocator, kind: ScaffoldKind, args: []const []const u8) !void {
    const cwd = std.Io.Dir.cwd();
    if (kind == .database) {
        if (args.len != 0) return usage();
        try requireProject(io);
        try addDatabase(io, allocator, cwd);
        std.debug.print("Created src/modules/database/ and linked PostgreSQL in build.zig.\nSet DATABASE_URL, and on Windows or macOS POSTGRES_PREFIX to the PostgreSQL directory.\n", .{});
        return;
    }
    if (args.len != 1 or !validSymbolName(args[0])) return error.InvalidGeneratorName;
    try requireProject(io);
    const name = args[0];
    switch (kind) {
        .database => unreachable,
        .resource => {
            try addResource(io, allocator, cwd, name);
            std.debug.print("Created src/modules/{s}/ and registered it in src/app.zig.\nRoutes: GET /{s}, GET /{s}/:id, POST /{s}\n", .{ name, name, name, name });
        },
        .middleware => {
            const path = try std.fmt.allocPrint(allocator, "src/middleware/{s}.zig", .{name});
            try writeNew(io, cwd, path,
                \\const w = @import("kokow");
                \\
                \\/// Runs around every handler it is attached to.
                \\pub fn middleware(ctx: *w.Context, next: w.Next) !w.Response {
                \\    return next.run(ctx);
                \\}
                \\
            );
            std.debug.print("Created {s}. Attach it in src/app.zig: try app.use(@import(\"middleware/{s}.zig\").middleware);\n", .{ path, name });
        },
    }
}

fn newProject(io: std.Io, allocator: std.mem.Allocator, args: []const []const u8) !void {
    if (args.len == 0 or args[0].len == 0) return usage();
    const name = args[0];
    if (!validProjectName(name)) return error.InvalidProjectName;
    var framework_path: ?[]const u8 = null;
    var index: usize = 1;
    while (index < args.len) : (index += 1) {
        if (std.mem.eql(u8, args[index], "--framework-path")) {
            index += 1;
            if (index >= args.len) return usage();
            framework_path = args[index];
        } else return usage();
    }

    if (framework_path) |path| try requireCheckout(io, allocator, path);
    const normalized_framework_path: ?[]u8 = if (framework_path) |path| try localDependencyPath(io, allocator, name, path) else null;
    defer if (normalized_framework_path) |path| allocator.free(path);
    const cwd = std.Io.Dir.cwd();
    cwd.access(io, name, .{}) catch |err| switch (err) {
        error.FileNotFound => {},
        else => return err,
    };
    if (cwd.access(io, name, .{})) |_| return error.ProjectAlreadyExists else |_| {}
    try cwd.createDirPath(io, name);
    // This command created the directory, so a failure can remove it again.
    errdefer cwd.deleteTree(io, name) catch {};

    // Only a local checkout is written here; `zig fetch` adds the others.
    const local_dependency = if (normalized_framework_path) |path|
        try std.fmt.allocPrint(allocator, ".kokow = .{{ .path = \"{s}\" }}, ", .{path})
    else
        try allocator.dupe(u8, "");
    defer allocator.free(local_dependency);

    var project = try cwd.openDir(io, name, .{});
    defer project.close(io);
    // The high half of a fingerprint is fixed by the package name `app`; the
    // low half identifies this project.
    var id: u32 = 0;
    io.random(std.mem.asBytes(&id));
    const fingerprint = try std.fmt.allocPrint(allocator, "0x{x:0>8}{x:0>8}", .{ std.hash.Crc32.hash("app"), @max(1, @min(id, std.math.maxInt(u32) - 1)) });
    for (app_files) |template| {
        const with_dependency = try std.mem.replaceOwned(u8, allocator, template.contents, "// __KOKOW_DEPENDENCY__", local_dependency);
        const contents = try std.mem.replaceOwned(u8, allocator, with_dependency, "__FINGERPRINT__", fingerprint);
        try writeNew(io, project, template.path, contents);
    }
    try addResource(io, allocator, project, "users");
    if (framework_path == null) try fetchLatest(io, name, "kokow", framework_url);
    std.debug.print("Created {s}.\n\n  cd {s}\n  kokow dev\n\nThen open http://127.0.0.1:8080/users\n", .{ name, name });
}

/// Records the newest revision and its hash in the project's build.zig.zon.
fn fetchLatest(io: std.Io, project: []const u8, comptime name: []const u8, url: []const u8) !void {
    var child = std.process.spawn(io, .{
        .argv = &.{ "zig", "fetch", "--save=" ++ name, url },
        .cwd = .{ .path = project },
    }) catch return error.ZigUnavailable;
    const term = try child.wait(io);
    if (term != .exited or term.exited != 0) return error.FetchFailed;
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
    if (std.fs.path.isAbsolute(relative_path)) {
        return error.CrossVolumeFrameworkPath;
    }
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

fn requireCheckout(io: std.Io, allocator: std.mem.Allocator, framework_path: []const u8) !void {
    const manifest = try std.fs.path.join(allocator, &.{ framework_path, "build.zig.zon" });
    defer allocator.free(manifest);
    std.Io.Dir.cwd().access(io, manifest, .{}) catch return error.FrameworkPathNotFound;
}

fn requireProject(io: std.Io) !void {
    for ([_][]const u8{ "build.zig", "build.zig.zon" }) |path| {
        std.Io.Dir.cwd().access(io, path, .{}) catch return error.NotAProject;
    }
}

fn runProjectCommand(io: std.Io, allocator: std.mem.Allocator, command: ProjectCommand, extra: []const []const u8) !void {
    try requireProject(io);
    var argv: std.ArrayList([]const u8) = .empty;
    defer argv.deinit(allocator);
    try argv.append(allocator, "zig");
    try argv.append(allocator, "build");
    switch (command) {
        .build_cmd => {},
        .test_cmd => try argv.append(allocator, "test"),
        .run_cmd => try argv.append(allocator, "run"),
    }
    try argv.appendSlice(allocator, extra);
    return runChild(io, argv.items);
}

/// The application holds the migrations, so it runs them itself.
fn migrate(io: std.Io, allocator: std.mem.Allocator, args: []const []const u8) !void {
    try requireProject(io);
    var argv: std.ArrayList([]const u8) = .empty;
    defer argv.deinit(allocator);
    try argv.appendSlice(allocator, &.{ "zig", "build", "run", "--", "migrate" });
    try argv.appendSlice(allocator, args);
    return runChild(io, argv.items);
}

/// Reports every problem rather than stopping at the first one.
fn doctor(io: std.Io, allocator: std.mem.Allocator) !void {
    var healthy = true;
    const in_project = if (requireProject(io)) true else |_| false;
    if (in_project) {
        std.debug.print("ok    project files\n", .{});
    } else std.debug.print("note  not inside a project; checking tools only\n", .{});

    if (toolVersion(io, allocator, &.{ "zig", "version" })) |found| {
        if (std.mem.eql(u8, found, zig_version)) {
            std.debug.print("ok    zig {s}\n", .{found});
        } else {
            std.debug.print("fail  zig {s}; this release is built and tested with {s}\n", .{ found, zig_version });
            healthy = false;
        }
    } else |_| {
        std.debug.print("fail  zig is not on PATH\n", .{});
        healthy = false;
    }

    if (portIsFree(io, default_port)) {
        std.debug.print("ok    port {d} is free\n", .{default_port});
    } else std.debug.print("note  port {d} is unavailable; run with another one: kokow run -- 9000\n", .{default_port});

    if (!healthy) return error.ReportedFailure;
}

const default_port: u16 = 8080;

fn toolVersion(io: std.Io, allocator: std.mem.Allocator, argv: []const []const u8) ![]const u8 {
    const result = try std.process.run(allocator, io, .{ .argv = argv });
    if (result.term != .exited or result.term.exited != 0) return error.ToolFailed;
    return std.mem.trim(u8, result.stdout, " \r\n\t");
}

fn atLeast(version: []const u8, minimum: []const u8) bool {
    const found = std.SemanticVersion.parse(std.mem.trimStart(u8, version, "v")) catch return false;
    const wanted = std.SemanticVersion.parse(minimum) catch return false;
    return found.order(wanted) != .lt;
}

fn portIsFree(io: std.Io, port: u16) bool {
    const address: std.Io.net.IpAddress = .{ .ip4 = .loopback(port) };
    var listener = listening.listen(address) catch return false;
    listening.close(io, &listener);
    return true;
}

fn dev(io: std.Io, allocator: std.mem.Allocator, extra: []const []const u8) !void {
    try requireProject(io);
    const run_args = try std.mem.concat(allocator, []const u8, &.{ &.{ "zig", "build", "run" }, extra });
    const interrupt = try dev_process.Interrupt.install();
    defer interrupt.deinit();
    var previous = try scanProject(io, allocator);
    var restart = true;
    var running = false;
    var process: dev_process.Process = undefined;
    defer if (running) {
        _ = process.finish(io) catch {};
    };
    std.debug.print("kokow dev: watching src/ and build files\n", .{});
    while (!dev_process.Interrupt.requested()) {
        if (restart) {
            process.start(io, run_args) catch |err| {
                std.debug.print("kokow dev: could not start zig build run: {s}\n", .{@errorName(err)});
                return err;
            };
            running = true;
            restart = false;
        }
        try std.Io.sleep(io, .fromMilliseconds(250), .awake);
        if (dev_process.Interrupt.requested()) break;
        const current = try scanProject(io, allocator);
        if (current != previous) {
            previous = current;
            if (running) {
                running = false;
                _ = try process.finish(io);
            }
            std.debug.print("kokow dev: files changed; rebuilding\n", .{});
            restart = true;
        } else if (running and process.done.load(.acquire)) {
            running = false;
            const term = try process.finish(io);
            std.debug.print("kokow dev: zig build run {f}; waiting for edits\n", .{term});
        }
    }
}

fn scanProject(io: std.Io, allocator: std.mem.Allocator) !u64 {
    return projectFingerprint(io, allocator) catch |err| {
        std.debug.print("kokow dev: source scan failed: {s}\n", .{@errorName(err)});
        return err;
    };
}

fn projectFingerprint(io: std.Io, allocator: std.mem.Allocator) !u64 {
    var root = try std.Io.Dir.cwd().openDir(io, ".", .{ .iterate = true });
    defer root.close(io);
    var walker = try root.walkSelectively(allocator);
    defer walker.deinit();
    var fingerprint: u64 = 0;
    while (try walker.next(io)) |entry| {
        if (entry.kind == .directory) {
            if (entry.depth() <= 32 and (entry.depth() > 1 or std.mem.eql(u8, entry.basename, "src"))) {
                walker.enter(io, entry) catch |err| switch (err) {
                    error.FileNotFound => continue,
                    else => return err,
                };
            }
            continue;
        }
        if (entry.kind != .file) continue;
        if (entry.depth() == 1 and !std.mem.eql(u8, entry.path, "build.zig") and
            !std.mem.eql(u8, entry.path, "build.zig.zon") and !std.mem.eql(u8, entry.path, ".env")) continue;
        const stat = entry.dir.statFile(io, entry.basename, .{}) catch |err| switch (err) {
            error.FileNotFound => continue,
            else => return err,
        };
        var entry_hash = std.hash.Wyhash.hash(0, entry.path);
        entry_hash = std.hash.Wyhash.hash(entry_hash, std.mem.asBytes(&stat.mtime));
        entry_hash = std.hash.Wyhash.hash(entry_hash, std.mem.asBytes(&stat.size));
        fingerprint +%= entry_hash;
    }
    return fingerprint;
}

fn runChild(io: std.Io, argv: []const []const u8) !void {
    var child = std.process.spawn(io, .{ .argv = argv }) catch |err| switch (err) {
        error.FileNotFound => return error.ZigUnavailable,
        else => return err,
    };
    const term = try child.wait(io);
    switch (term) {
        .exited => |code| if (code != 0) return error.ChildProcessFailed,
        else => return error.ChildProcessFailed,
    }
}

test "user mistakes are explained and defects keep their trace" {
    for ([_]anyerror{ error.InvalidProjectName, error.ProjectAlreadyExists, error.CrossVolumeFrameworkPath, error.FrameworkPathNotFound, error.InvalidGeneratorName, error.GeneratedFileAlreadyExists, error.MissingModuleMarker, error.NotAProject, error.ZigUnavailable, error.FetchFailed }) |err| {
        try std.testing.expect(explain(err).?.len != 0);
    }
    try std.testing.expectEqual(@as(?[]const u8, null), explain(error.OutOfMemory));
}

test "project and resource names are bounded to safe characters" {
    for ([_][]const u8{ "app", "my-app", "app_2" }) |name| try std.testing.expect(validProjectName(name));
    for ([_][]const u8{ "", ".", "..", "a b", "a/b", "a\\b", "c:x", "a\"b" }) |name| try std.testing.expect(!validProjectName(name));
    try std.testing.expect(validSymbolName("order_items2"));
    for ([_][]const u8{ "", "2users", "_x", "Users", "user-list", "a.b", "health" }) |name| try std.testing.expect(!validSymbolName(name));
}

test "the generated build file can be extended with PostgreSQL" {
    const build_file = try std.mem.replaceOwned(u8, std.testing.allocator, @embedFile("templates/app/build.zig"), "\r\n", "\n");
    defer std.testing.allocator.free(build_file);
    try std.testing.expect(std.mem.find(u8, build_file, dependency_line) != null);
    try std.testing.expect(std.mem.find(u8, build_file, install_line) != null);
}

test "resource names become type names" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectEqualStrings("OrderItems", try typeName(arena.allocator(), "order_items"));
}
