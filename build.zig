const std = @import("std");

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const mod = b.addModule("kokow", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const demo = b.addExecutable(.{
        .name = "kokow-demo",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/server.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "kokow", .module = mod }},
        }),
    });
    b.installArtifact(demo);
    const run = b.addRunArtifact(demo);
    run.addPassthruArgs();
    b.step("run", "Run the loopback demonstration server").dependOn(&run.step);

    const tests = b.addTest(.{ .root_module = mod });
    const run_tests = b.addRunArtifact(tests);
    const integration_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/integration/http_server.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "kokow", .module = mod }},
        }),
    });
    const run_integration_tests = b.addRunArtifact(integration_tests);
    const test_step = b.step("test", "Run framework and integration tests");
    test_step.dependOn(&run_tests.step);
    test_step.dependOn(&run_integration_tests.step);

    // Toolchain-only dependency. The default framework module imports no IDL
    // compiler. Generation runs on the host even for cross-compiled targets.
    if (b.option(bool, "with-idl", "Enable the pinned Koko IDL contract example") orelse false) {
        const idl = try b.dependencyLazy("koko_idl", .{ .target = b.graph.host, .optimize = .Debug });
        const compiler = idl.artifact("koko-idl");
        const validate = b.addRunArtifact(compiler);
        validate.addArg("check");
        validate.addFileArg(b.path("examples/contracts/echo.idl"));

        const generate = b.addRunArtifact(compiler);
        generate.step.dependOn(&validate.step);
        generate.addArg("generate");
        generate.addFileArg(b.path("examples/contracts/echo.idl"));
        const generated_file = generate.addOutputFileArg("echo.generated.zig");
        const generated = b.createModule(.{
            .root_source_file = generated_file,
            .target = b.graph.host,
            .optimize = .Debug,
        });
        const host_framework = b.createModule(.{
            .root_source_file = b.path("src/root.zig"),
            .target = b.graph.host,
            .optimize = .Debug,
        });
        const contract_test = b.addTest(.{
            .root_module = b.createModule(.{
                .root_source_file = b.path("examples/contracts/echo_test.zig"),
                .target = b.graph.host,
                .optimize = .Debug,
                .imports = &.{
                    .{ .name = "kokow", .module = host_framework },
                    .{ .name = "contract", .module = generated },
                },
            }),
        });
        const run_contract = b.addRunArtifact(contract_test);
        b.step("idl-check", "Generate an IDL contract and exercise its native HTTP route").dependOn(&run_contract.step);
    }

    const fmt = b.addFmt(.{
        .paths = b.pathList(&.{ "src", "tests/integration/http_server.zig", "examples/server.zig", "examples/contracts/echo_test.zig", "build.zig", "build.zig.zon" }),
        .check = true,
    });
    b.step("fmt", "Check Zig formatting").dependOn(&fmt.step);
}
