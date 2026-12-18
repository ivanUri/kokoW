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
    const generate_native = b.addSystemCommand(&.{ "node", "__KOKOW_PATH__/tools/codegen/http-mapping.ts" });
    generate_native.addArg("--input");
    generate_native.addArg("contracts/health.http.json");
    generate_native.addArg("--output");
    generate_native.addArg("generated/health.generated.zig");
    const generate_client = b.addSystemCommand(&.{ "node", "__KOKOW_PATH__/tools/codegen/openapi-client.ts" });
    generate_client.step.dependOn(&generate_native.step);
    generate_client.addArg("--input");
    generate_client.addArg("contracts/health.http.json");
    generate_client.addArg("--openapi");
    generate_client.addArg("generated/health.openapi.json");
    generate_client.addArg("--client");
    generate_client.addArg("generated/health.ts");
    b.step("generate", "Generate contracts and clients").dependOn(&generate_client.step);
}
