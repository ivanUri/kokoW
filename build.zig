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

    const cli = b.addExecutable(.{
        .name = "kokow",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/cli/src/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    b.installArtifact(cli);
    b.step("cli", "Build the KokoW developer CLI").dependOn(&cli.step);

    const facade_bench = b.addExecutable(.{
        .name = "kokow-facade-bench",
        .root_module = b.createModule(.{
            .root_source_file = b.path("benchmarks/facade.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "kokow", .module = mod }},
        }),
    });
    const install_facade = b.addInstallArtifact(facade_bench, .{});
    b.step("facade-bench", "Install the high-level versus low-level benchmark").dependOn(&install_facade.step);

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
    const test_step = b.step("test", "Run framework, taxonomy and integration tests");
    test_step.dependOn(&run_tests.step);
    test_step.dependOn(&run_integration_tests.step);

    const taxonomy_step = b.step("taxonomy-test", "Run repository-level taxonomy tests");
    const taxonomy_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/taxonomy.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "kokow", .module = mod }},
        }),
    });
    const run_taxonomy_tests = b.addRunArtifact(taxonomy_tests);
    taxonomy_step.dependOn(&run_taxonomy_tests.step);
    test_step.dependOn(&run_taxonomy_tests.step);

    // Toolchain-only dependency. The default framework module imports no IDL
    // compiler. Generation runs on the host even for cross-compiled targets.
    if (b.option(bool, "with-idl", "Enable the pinned Koko IDL contract example") orelse false) {
        const idl = try b.dependencyLazy("koko_idl", .{ .target = b.graph.host, .optimize = .Debug });
        const compiler = idl.artifact("koko-idl");
        const idl_check = b.step("idl-check", "Generate IDL contracts and exercise their native HTTP routes");
        for ([_][]const u8{ "echo", "path-query" }) |fixture| {
            const validate = b.addRunArtifact(compiler);
            validate.addArg("check");
            validate.addFileArg(b.path(b.fmt("examples/koko-api/contracts/{s}.idl", .{fixture})));

            const generate = b.addRunArtifact(compiler);
            generate.step.dependOn(&validate.step);
            generate.addArg("generate");
            generate.addFileArg(b.path(b.fmt("examples/koko-api/contracts/{s}.idl", .{fixture})));
            const generated_file = generate.addOutputFileArg(b.fmt("{s}.generated.zig", .{fixture}));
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
            const mapping_generate = b.addSystemCommand(&.{"node"});
            mapping_generate.addFileArg(b.path("tools/codegen/http-mapping.ts"));
            mapping_generate.addArg("--input");
            mapping_generate.addFileArg(b.path(b.fmt("examples/koko-api/contracts/{s}.http.json", .{fixture})));
            mapping_generate.addArg("--output");
            const generated_mapping_file = mapping_generate.addOutputFileArg(b.fmt("{s}.http.generated.zig", .{fixture}));
            mapping_generate.step.dependOn(&validate.step);
            const generated_mapping = b.createModule(.{
                .root_source_file = generated_mapping_file,
                .target = b.graph.host,
                .optimize = .Debug,
                .imports = &.{
                    .{ .name = "kokow", .module = host_framework },
                    .{ .name = "contract", .module = generated },
                },
            });
            const contract_test = b.addTest(.{
                .root_module = b.createModule(.{
                    .root_source_file = b.path(b.fmt("examples/koko-api/contracts/{s}_test.zig", .{fixture})),
                    .target = b.graph.host,
                    .optimize = .Debug,
                    .imports = &.{
                        .{ .name = "kokow", .module = host_framework },
                        .{ .name = "contract", .module = generated },
                        .{ .name = "mapping", .module = generated_mapping },
                    },
                }),
            });
            const run_contract = b.addRunArtifact(contract_test);
            idl_check.dependOn(&run_contract.step);
        }
    }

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
        const ws_demo_module = b.createModule(.{
            .root_source_file = b.path("examples/websocket.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{ .{ .name = "kokow", .module = mod }, .{ .name = "ws_adapter", .module = adapter_module } },
        });
        const ws_demo = b.addExecutable(.{ .name = "kokow-ws-demo", .root_module = ws_demo_module });
        const install_ws = b.addInstallArtifact(ws_demo, .{});
        b.step("websocket-demo", "Build a real HTTP upgrade WebSocket demo").dependOn(&install_ws.step);
        check.dependOn(&install_ws.step);
    }

    const fmt = b.addFmt(.{
        .paths = b.pathList(&.{
            "src",
            "tests/integration/http_server.zig",
            "tests/taxonomy.zig",
            "tests/unit/contracts.zig",
            "tests/unit/observability.zig",
            "tests/contract/http_mapping.zig",
            "tests/conformance/http1.zig",
            "tests/security/boundaries.zig",
            "tests/fuzz/http_targets.zig",
            "examples/server.zig",
            "examples/websocket.zig",
            "benchmarks/facade.zig",
            "examples/koko-api/build.zig",
            "examples/koko-api/src",
            "examples/koko-api/contracts/echo_test.zig",
            "examples/koko-api/contracts/path-query_test.zig",
            "tools/cli/src",
            "tools/cli/src/templates",
            "build.zig",
            "build.zig.zon",
        }),
        .check = true,
    });
    b.step("fmt", "Check Zig formatting").dependOn(&fmt.step);
}
