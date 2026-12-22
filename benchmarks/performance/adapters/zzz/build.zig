const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const zzz = b.dependency("zzz", .{ .target = target, .optimize = optimize }).module("zzz");
    const exe = b.addExecutable(.{
        .name = "zzz-perf-server",
        .root_module = b.createModule(.{ .root_source_file = b.path("server.zig"), .target = target, .optimize = optimize, .imports = &.{.{ .name = "zzz", .module = zzz }} }),
    });
    b.installArtifact(exe);
    const run = b.addRunArtifact(exe);
    run.addPassthruArgs();
    b.step("run", "Run the zzz Performance Lab adapter").dependOn(&run.step);
}
