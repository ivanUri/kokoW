const std = @import("std");

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const mod = b.addModule("kokow", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const tests = b.addTest(.{ .root_module = mod });
    const run_tests = b.addRunArtifact(tests);
    b.step("test", "Run framework unit tests").dependOn(&run_tests.step);

    if (b.option(bool, "with-websocket", "Enable the pinned Koko WebSocket transport adapter") orelse false) {
        const websocket = try b.dependencyLazy("koko_websocket", .{ .target = target, .optimize = optimize });
        const adapter_module = b.createModule(.{
            .root_source_file = b.path("src/runtime/websocket.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "websocket", .module = websocket.module("websocket") }},
        });
        const adapter = b.addTest(.{ .root_module = adapter_module });
        const run_adapter = b.addRunArtifact(adapter);
        const check = b.step("websocket-check", "Exercise the optional Koko WebSocket adapter");
        check.dependOn(&run_adapter.step);
    }

    const cli = b.addExecutable(.{
        .name = "kokow",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/cli/src/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    cli.root_module.addAnonymousImport("listener", .{ .root_source_file = b.path("src/runtime/listener.zig") });
    b.step("cli", "Build and install the kokow developer CLI").dependOn(&b.addInstallArtifact(cli, .{}).step);
    const cli_tests = b.addTest(.{ .root_module = cli.root_module });
    b.top_level_steps.get("test").?.step.dependOn(&b.addRunArtifact(cli_tests).step);

    const examples = b.step("examples", "Build the example programs");
    const hello = b.addExecutable(.{
        .name = "hello",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/hello.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "kokow", .module = mod }},
        }),
    });
    examples.dependOn(&b.addInstallArtifact(hello, .{}).step);
    b.step("hello", "Run the hello example").dependOn(&b.addRunArtifact(hello).step);

    const fmt = b.addFmt(.{
        .paths = b.pathList(&.{
            "src",
            "examples",
            "tools/cli/src",
            "build.zig",
            "build.zig.zon",
        }),
        .check = true,
    });
    b.step("fmt", "Check Zig formatting").dependOn(&fmt.step);
}
