//! KokoW developer CLI. This executable is build-time tooling only; it is not
//! imported by the native framework runtime.
const std = @import("std");
const dev_process = @import("dev_process.zig");
const listening = @import("listener");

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

const ProjectCommand = enum { build_cmd, test_cmd, generate_cmd, run_cmd };
const ScaffoldKind = enum { route, module, middleware, service };
const cli_version = "0.1.0-dev";
const zig_version = "0.17.1";
/// First release that runs the TypeScript generators without a flag.
const node_minimum = "22.18.0";
/// New projects take whatever this repository holds when they are created. The
/// compiler revision stays in the templates: later ones generate UTF-16 strings
/// that the HTTP mapping does not accept yet.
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
        error.UnknownTemplate => "unknown template. Choose minimal, api or fullstack.",
        error.ProjectAlreadyExists => "that directory already exists. Pick another name or remove it first.",
        error.CrossVolumeFrameworkPath => "--framework-path must be on the same drive as the new project. Create the project on that drive, or omit the option to use the pinned release.",
        error.FrameworkPathNotFound => "--framework-path does not point to a KokoW checkout (no build.zig.zon there).",
        error.InvalidGeneratorName => "expected one name made of letters, digits and _, not starting with a digit. Example: kokow generate route users",
        error.GeneratedFileAlreadyExists => "that file already exists and was left unchanged.",
        error.ChildProcessFailed => "the command above failed.",
        error.NotAProject => "no build.zig and build.zig.zon here. Run this inside a project, or create one with: kokow new <name>",
        error.ZigUnavailable => "cannot run zig. Install Zig " ++ zig_version ++ " and put it on PATH.",
        error.FetchFailed => "could not download the dependencies, so no project was created. Check the network and git access to github.com.",
        error.NodeUnavailable => "cannot run node. Install Node.js " ++ node_minimum ++ " or newer and put it on PATH.",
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
    if (std.mem.eql(u8, args[1], "generate")) {
        if (args.len >= 3) if (parseScaffoldKind(args[2])) |kind| return generateScaffold(init.io, allocator, kind, args[3..]);
        return runProjectCommand(init.io, allocator, .generate_cmd, args[2..]);
    }
    if (std.mem.eql(u8, args[1], "run")) return runProjectCommand(init.io, allocator, .run_cmd, args[2..]);
    if (std.mem.eql(u8, args[1], "check")) return checkProject(init.io, allocator, args[2..]);
    if (std.mem.eql(u8, args[1], "doctor")) return doctor(init.io, allocator);
    return usage();
}

fn usage() !void {
    printHelp();
    return error.InvalidArguments;
}

fn printHelp() void {
    std.debug.print(
        "KokoW native CLI {s}\n\nUsage:\n  kokow new <name> [--template minimal|api|fullstack] [--framework-path PATH]\n  kokow dev [--no-generate] [zig build options] [-- app arguments]\n  kokow build [zig build options]\n  kokow run [zig build options] [-- app arguments]\n  kokow test [zig build options]\n  kokow check\n  kokow doctor\n  kokow generate [route|module|middleware|service] <name>\n  kokow generate [zig build options]\n  kokow --help\n  kokow --version\n",
        .{cli_version},
    );
}

fn parseScaffoldKind(value: []const u8) ?ScaffoldKind {
    if (std.mem.eql(u8, value, "route")) return .route;
    if (std.mem.eql(u8, value, "module")) return .module;
    if (std.mem.eql(u8, value, "middleware")) return .middleware;
    if (std.mem.eql(u8, value, "service")) return .service;
    return null;
}

fn validSymbolName(name: []const u8) bool {
    if (name.len == 0 or (std.ascii.isDigit(name[0]))) return false;
    for (name) |character| if (!(std.ascii.isAlphanumeric(character) or character == '_')) return false;
    return true;
}

fn generateScaffold(io: std.Io, allocator: std.mem.Allocator, kind: ScaffoldKind, args: []const []const u8) !void {
    if (args.len != 1 or !validSymbolName(args[0])) return error.InvalidGeneratorName;
    const name = args[0];
    const subdirectory: []const u8 = switch (kind) {
        .route => "routes",
        .module => "modules",
        .middleware => "middleware",
        .service => "services",
    };
    const output_path = try std.fmt.allocPrint(allocator, "src/{s}/{s}.zig", .{ subdirectory, name });
    defer allocator.free(output_path);
    const cwd = std.Io.Dir.cwd();
    cwd.access(io, output_path, .{}) catch |err| switch (err) {
        error.FileNotFound => {},
        else => return err,
    };
    if (cwd.access(io, output_path, .{})) |_| return error.GeneratedFileAlreadyExists else |_| {}
    const source_dir = try std.fmt.allocPrint(allocator, "src/{s}", .{subdirectory});
    defer allocator.free(source_dir);
    try cwd.createDirPath(io, source_dir);
    const contents = switch (kind) {
        .route => try std.fmt.allocPrint(allocator, "const w = @import(\"kokow\");\n\npub fn handler(ctx: *w.Context) !w.Response {{\n    return ctx.text(\"TODO: implement {s}\");\n}}\n", .{name}),
        .module => try std.fmt.allocPrint(allocator, "const w = @import(\"kokow\");\n\npub const definition: w.Module = .{{ .name = \"{s}\" }};\n", .{name}),
        .middleware => try std.fmt.allocPrint(allocator, "const w = @import(\"kokow\");\n\npub fn middleware(ctx: *w.Context, next: w.Next) !w.Response {{\n    return next.run(ctx);\n}}\n", .{}),
        .service => try std.fmt.allocPrint(allocator, "const std = @import(\"std\");\n\npub const Service = struct {{\n    allocator: std.mem.Allocator,\n\n    pub fn init(allocator: std.mem.Allocator) Service {{\n        return .{{ .allocator = allocator }};\n    }}\n}};\n", .{}),
    };
    defer allocator.free(contents);
    const file = try cwd.createFile(io, output_path, .{ .exclusive = true });
    defer file.close(io);
    try file.writeStreamingAll(io, contents);
    std.debug.print("Generated {s}\n", .{output_path});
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

    for (templates) |template| {
        const output_path = try std.fs.path.join(allocator, &.{ name, template.path });
        defer allocator.free(output_path);
        if (std.fs.path.dirname(output_path)) |parent| try cwd.createDirPath(io, parent);
        const file = try cwd.createFile(io, output_path, .{ .exclusive = true });
        defer file.close(io);
        const dependency_contents = try std.mem.replaceOwned(u8, allocator, template.contents, "// __KOKOW_DEPENDENCY__", local_dependency);
        defer allocator.free(dependency_contents);
        try file.writeStreamingAll(io, dependency_contents);
    }
    if (framework_path == null) try fetchLatest(io, name, "kokow", framework_url);
    std.debug.print("Created {s} ({s} template).\n\n  cd {s}\n  zig build run\n\nOpen http://127.0.0.1:8080/health. Run zig build test to verify.\n", .{ name, template_name, name });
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
        .generate_cmd => try argv.append(allocator, "generate"),
        .run_cmd => try argv.append(allocator, "run"),
    }
    try argv.appendSlice(allocator, extra);
    return runChild(io, argv.items);
}

fn checkProject(io: std.Io, allocator: std.mem.Allocator, extra: []const []const u8) !void {
    try runProjectCommand(io, allocator, .test_cmd, extra);
    const cwd = std.Io.Dir.cwd();
    cwd.access(io, "scripts/architecture.ts", .{}) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return err,
    };
    try runChild(io, &.{ "node", "scripts/architecture.ts" });
}

/// Reports every problem rather than stopping at the first one.
fn doctor(io: std.Io, allocator: std.mem.Allocator) !void {
    var healthy = true;
    const cwd = std.Io.Dir.cwd();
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

    const needs_node = if (cwd.access(io, "contracts", .{})) true else |_| false;
    if (toolVersion(io, allocator, &.{ "node", "--version" })) |found| {
        if (atLeast(found, node_minimum)) {
            std.debug.print("ok    node {s}\n", .{found});
        } else {
            std.debug.print("{s}  node {s}; code generation needs {s} or newer\n", .{ if (needs_node) "fail" else "note", found, node_minimum });
            if (needs_node) healthy = false;
        }
    } else |_| {
        std.debug.print("{s}  node is not on PATH; only contract code generation needs it\n", .{if (needs_node) "fail" else "note"});
        if (needs_node) healthy = false;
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
    const auto_generate = extra.len == 0 or !std.mem.eql(u8, extra[0], "--no-generate");
    const flags = if (auto_generate) extra else extra[1..];
    const build_flags = flags[0..for (flags, 0..) |arg, index| {
        if (std.mem.eql(u8, arg, "--")) break index;
    } else flags.len];
    const run_args = try std.mem.concat(allocator, []const u8, &.{ &.{ "zig", "build", "run" }, flags });
    defer allocator.free(run_args);
    const generate_args = try std.mem.concat(allocator, []const u8, &.{ &.{ "zig", "build", "generate" }, build_flags });
    defer allocator.free(generate_args);

    const interrupt = try dev_process.Interrupt.install();
    defer interrupt.deinit();
    var previous = try scanProject(io, allocator);
    var generate = auto_generate and previous.contract_count != 0;
    var restart = true;
    const Phase = enum { generate, run };
    var phase: ?Phase = null;
    var process: dev_process.Process = undefined;
    defer if (phase != null) {
        _ = process.finish(io) catch {};
    };
    std.debug.print("kokow dev: watching Zig, IDL and HTTP mappings\n", .{});
    while (!dev_process.Interrupt.requested()) {
        if (restart) {
            const next: Phase = if (generate) .generate else .run;
            process.start(io, if (generate) generate_args else run_args) catch |err| {
                std.debug.print("kokow dev: could not start zig build {t}: {s}\n", .{ next, @errorName(err) });
                return err;
            };
            phase = next;
            restart = false;
        }
        try std.Io.sleep(io, .fromMilliseconds(250), .awake);
        if (dev_process.Interrupt.requested()) break;
        const current = try scanProject(io, allocator);
        if (!std.meta.eql(current, previous)) {
            const contract_changed = current.contract_count != previous.contract_count or current.contracts != previous.contracts;
            generate = auto_generate and (generate or contract_changed);
            previous = current;
            if (phase != null) {
                phase = null;
                _ = try process.finish(io);
            }
            std.debug.print("kokow dev: inputs changed; rebuilding\n", .{});
            restart = true;
        } else if (phase != null and process.done.load(.acquire)) {
            const finished = phase.?;
            phase = null;
            const term = try process.finish(io);
            if (finished == .generate and term.success()) {
                generate = false;
                restart = true;
            } else {
                std.debug.print("kokow dev: zig build {t} {f}; waiting for edits\n", .{ finished, term });
            }
        }
    }
}

const Fingerprint = struct {
    source: u64 = 0,
    contracts: u64 = 0,
    contract_count: usize = 0,
};

fn scanProject(io: std.Io, allocator: std.mem.Allocator) !Fingerprint {
    return projectFingerprint(io, allocator) catch |err| {
        std.debug.print("kokow dev: source scan failed: {s}\n", .{@errorName(err)});
        return err;
    };
}

fn projectFingerprint(io: std.Io, allocator: std.mem.Allocator) !Fingerprint {
    var root = try std.Io.Dir.cwd().openDir(io, ".", .{ .iterate = true });
    defer root.close(io);
    var walker = try root.walkSelectively(allocator);
    defer walker.deinit();
    var fingerprint: Fingerprint = .{};
    while (try walker.next(io)) |entry| {
        if (entry.kind == .directory) {
            const source_dir = std.mem.eql(u8, entry.basename, "src") or std.mem.eql(u8, entry.basename, "contracts");
            if (entry.depth() <= 32 and (entry.depth() > 1 or source_dir)) {
                walker.enter(io, entry) catch |err| switch (err) {
                    error.FileNotFound => continue,
                    else => return err,
                };
            }
            continue;
        }
        if (entry.kind != .file) continue;
        const contract = std.mem.endsWith(u8, entry.basename, ".idl") or std.mem.endsWith(u8, entry.basename, ".http.json");
        if (!contract and entry.depth() == 1 and !std.mem.eql(u8, entry.path, "build.zig") and
            !std.mem.eql(u8, entry.path, "build.zig.zon")) continue;
        const stat = entry.dir.statFile(io, entry.basename, .{}) catch |err| switch (err) {
            error.FileNotFound => continue,
            else => return err,
        };
        var entry_hash = std.hash.Wyhash.hash(0, entry.path);
        entry_hash = std.hash.Wyhash.hash(entry_hash, std.mem.asBytes(&stat.mtime));
        entry_hash = std.hash.Wyhash.hash(entry_hash, std.mem.asBytes(&stat.size));
        if (contract) {
            fingerprint.contract_count += 1;
            fingerprint.contracts +%= entry_hash;
        } else fingerprint.source +%= entry_hash;
    }
    return fingerprint;
}

fn runChild(io: std.Io, argv: []const []const u8) !void {
    var child = std.process.spawn(io, .{ .argv = argv }) catch |err| switch (err) {
        error.FileNotFound => return if (std.mem.eql(u8, argv[0], "node")) error.NodeUnavailable else error.ZigUnavailable,
        else => return err,
    };
    const term = try child.wait(io);
    switch (term) {
        .exited => |code| if (code != 0) return error.ChildProcessFailed,
        else => return error.ChildProcessFailed,
    }
}

test "user mistakes are explained and defects keep their trace" {
    for ([_]anyerror{ error.InvalidProjectName, error.UnknownTemplate, error.ProjectAlreadyExists, error.CrossVolumeFrameworkPath, error.FrameworkPathNotFound, error.InvalidGeneratorName, error.GeneratedFileAlreadyExists, error.NotAProject, error.ZigUnavailable, error.NodeUnavailable, error.FetchFailed }) |err| {
        try std.testing.expect(explain(err).?.len != 0);
    }
    try std.testing.expectEqual(@as(?[]const u8, null), explain(error.OutOfMemory));
}

test "project and symbol names are bounded to safe characters" {
    for ([_][]const u8{ "app", "my-app", "app_2" }) |name| try std.testing.expect(validProjectName(name));
    for ([_][]const u8{ "", ".", "..", "a b", "a/b", "a\\b", "c:x", "a\"b" }) |name| try std.testing.expect(!validProjectName(name));
    try std.testing.expect(validSymbolName("users_v2"));
    for ([_][]const u8{ "", "2users", "user-list", "a.b" }) |name| try std.testing.expect(!validSymbolName(name));
}

test "tool versions are compared by release number" {
    try std.testing.expect(atLeast("v22.23.5", node_minimum));
    try std.testing.expect(atLeast("v24.0.0", node_minimum));
    try std.testing.expect(!atLeast("v22.17.1", node_minimum));
    try std.testing.expect(!atLeast("not a version", node_minimum));
}
