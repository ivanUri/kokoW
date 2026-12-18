const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const kokow = b.dependency("kokow", .{ .target = target, .optimize = optimize });
    const app = b.addExecutable(.{
        .name = "fullstack",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "kokow", .module = kokow.module("kokow") }},
        }),
    });
    b.installArtifact(app);
    const run = b.addRunArtifact(app);
    run.step.dependOn(b.getInstallStep());
    b.step("run", "Run the full-stack API").dependOn(&run.step);
    const tests = b.addTest(.{ .root_module = app.root_module });
    const run_tests = b.addRunArtifact(tests);
    b.step("test", "Run application tests").dependOn(&run_tests.step);
    _ = b.step("generate", "Generate contracts and clients");
}
