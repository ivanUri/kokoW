const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const zinc = b.dependency("zinc", .{ .target = target, .optimize = optimize });
    const exe = b.addExecutable(.{
        .name = "zinc-perf-server",
        .root_module = b.createModule(.{ .root_source_file = b.path("server.zig"), .target = target, .optimize = optimize, .imports = &.{.{ .name = "zinc", .module = zinc.module("zinc") }} }),
    });
    b.installArtifact(exe);
    const run = b.addRunArtifact(exe);
    run.addPassthruArgs();
    b.step("run", "Run the Zinc Performance Lab adapter").dependOn(&run.step);
}
