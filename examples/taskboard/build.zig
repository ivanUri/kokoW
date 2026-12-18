const std = @import("std");

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const framework = b.dependency("kokow", .{ .target = target, .optimize = optimize });
    const mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "kokow", .module = framework.module("kokow") }},
    });
    // TypeScript is compiled by Node at build time; Zig embeds the generated JS.
    const transpile = b.addSystemCommand(&.{ "node", "--disable-warning=ExperimentalWarning" });
    transpile.addFileArg(b.path("scripts/compile-web.ts"));
    transpile.addFileArg(b.path("src/web/app.ts"));
    const web_js = transpile.addOutputFileArg("app.js");
    mod.addAnonymousImport("taskboard-js", .{ .root_source_file = web_js });
    const exe = b.addExecutable(.{ .name = "taskboard", .root_module = mod });
    b.installArtifact(exe);
    const run = b.addRunArtifact(exe);
    run.addPassthruArgs();
    b.step("run", "Run Taskboard on loopback").dependOn(&run.step);
    const tests = b.addTest(.{ .root_module = mod });
    const run_tests = b.addRunArtifact(tests);
    b.step("test", "Test Taskboard state and HTTP dispatch").dependOn(&run_tests.step);
}
