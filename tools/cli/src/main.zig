//! KokoW developer CLI. This executable is build-time tooling only; it is not
//! imported by the native framework runtime.
const std = @import("std");
const dev_process = @import("dev_process.zig");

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
const pinned_framework = "https://github.com/ivanUri/kokoW#77b523727d564fb006aef0472982375a53b12e58";
const pinned_framework_hash = "kokow-0.1.0-dev-nE0ulqIwEQApEZrpJG_DFB7xMBUvQmYyrLEZdCpeAf9D";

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
    if (std.fs.path.isAbsolute(relative_path)) {
        std.debug.print("kokow new: --framework-path must be on the project volume\n", .{});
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

fn runProjectCommand(io: std.Io, allocator: std.mem.Allocator, command: ProjectCommand, extra: []const []const u8) !void {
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

fn doctor(io: std.Io, allocator: std.mem.Allocator) !void {
    _ = allocator;
    const cwd = std.Io.Dir.cwd();
    for ([_][]const u8{ "build.zig", "build.zig.zon" }) |path| {
        cwd.access(io, path, .{}) catch {
            std.debug.print("doctor: missing {s}\n", .{path});
            return error.InvalidProject;
        };
    }
    runChild(io, &.{ "zig", "version" }) catch {
        std.debug.print("doctor: Zig executable is unavailable\n", .{});
        return error.ZigUnavailable;
    };
    std.debug.print("doctor: project files and Zig toolchain are available\n", .{});
}

fn dev(io: std.Io, allocator: std.mem.Allocator, extra: []const []const u8) !void {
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
    var child = try std.process.spawn(io, .{ .argv = argv });
    const term = try child.wait(io);
    switch (term) {
        .exited => |code| if (code != 0) return error.ChildProcessFailed,
        else => return error.ChildProcessFailed,
    }
}
