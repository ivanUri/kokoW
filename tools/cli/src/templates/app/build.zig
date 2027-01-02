const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const kokow = b.dependency("kokow", .{ .target = target, .optimize = optimize });

    const app = b.addExecutable(.{ .name = "app", .root_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "kokow", .module = kokow.module("kokow") }},
    }) });
    b.installArtifact(app);

    const run = b.addRunArtifact(app);
    run.addPassthruArgs();
    run.step.dependOn(b.getInstallStep());
    b.step("run", "Run the application").dependOn(&run.step);

    const tests = b.addTest(.{ .root_module = app.root_module });
    b.step("test", "Run the tests").dependOn(&b.addRunArtifact(tests).step);
}
