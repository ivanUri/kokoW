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
    // `doctor` must judge a port exactly as the server will.
    cli.root_module.addAnonymousImport("listener", .{ .root_source_file = b.path("src/runtime/listener.zig") });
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

    const perf_server = b.addExecutable(.{
        .name = "kokow-perf-server",
        .root_module = b.createModule(.{
            .root_source_file = b.path("benchmarks/performance/adapters/kokow/server.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "kokow", .module = mod }},
        }),
    });
    const install_perf_server = b.addInstallArtifact(perf_server, .{});
    b.step("perf-app", "Build the native KokoW Performance Lab adapter").dependOn(&install_perf_server.step);

    const perf_micro = b.addExecutable(.{
        .name = "kokow-perf-micro",
        .root_module = b.createModule(.{
            .root_source_file = b.path("benchmarks/performance/micro/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const perf_micro_run = b.addRunArtifact(perf_micro);
    perf_micro_run.addArg("100000");
    b.step("perf-micro", "Run dependency-free native Performance Lab microbenchmarks").dependOn(&perf_micro_run.step);

    const seo_bench = b.addExecutable(.{
        .name = "kokow-seo-bench",
        .root_module = b.createModule(.{
            .root_source_file = b.path("benchmarks/seo.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "kokow", .module = mod }},
        }),
    });
    const seo_bench_run = b.addRunArtifact(seo_bench);
    seo_bench_run.addArg("1000");
    b.step("seo-bench", "Measure native SEO rendering and discovery artifacts").dependOn(&seo_bench_run.step);

    const perf_test = b.addSystemCommand(&.{"node"});
    perf_test.addArg("--test");
    perf_test.addFileArg(b.path("benchmarks/performance/tests/statistics.test.ts"));
    perf_test.addFileArg(b.path("benchmarks/performance/tests/validator.test.ts"));
    perf_test.addFileArg(b.path("benchmarks/performance/tests/regression.test.ts"));
    perf_test.addFileArg(b.path("benchmarks/performance/tests/adapters.test.ts"));
    perf_test.addFileArg(b.path("benchmarks/performance/tests/adapter-integration.test.ts"));
    perf_test.addFileArg(b.path("benchmarks/performance/tests/cross-framework.test.ts"));
    perf_test.addFileArg(b.path("benchmarks/performance/tests/evidence.test.ts"));
    b.step("perf-test", "Run Performance Lab unit and contract tests").dependOn(&perf_test.step);

    const performanceCommand = struct {
        fn add(bld: *std.Build, step_name: []const u8, description: []const u8, args: []const []const u8) void {
            const command = bld.addSystemCommand(&.{"node"});
            command.addFileArg(bld.path("benchmarks/performance/harness/runner.ts"));
            for (args) |arg| command.addArg(arg);
            bld.step(step_name, description).dependOn(&command.step);
        }
    }.add;
    performanceCommand(b, "perf-quick", "Run the reproducible quick performance smoke", &.{ "--profile", "quick", "--framework", "kokow" });
    performanceCommand(b, "perf-standard", "Run the 30-second, five-repetition standard profile", &.{ "--profile", "standard", "--framework", "kokow" });
    performanceCommand(b, "perf-stress", "Run the bounded concurrency stress profile", &.{ "--profile", "stress", "--framework", "kokow" });
    performanceCommand(b, "perf-endurance", "Run the configured endurance profile", &.{ "--profile", "endurance", "--framework", "kokow" });
    performanceCommand(b, "perf-compare", "Run a quick profile against the latest compatible run", &.{ "--profile", "quick", "--framework", "kokow", "--compare-latest" });
    performanceCommand(b, "perf-report", "Print the latest generated Performance Lab report", &.{"--report-latest"});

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

    const cli_tests = b.addTest(.{ .root_module = cli.root_module });
    test_step.dependOn(&b.addRunArtifact(cli_tests).step);

    const compile_fail = b.addSystemCommand(&.{"node"});
    compile_fail.addFileArg(b.path("tests/compile_fail/run.js"));
    compile_fail.setEnvironmentVariable("ZIG", b.graph.zig_exe);
    compile_fail.has_side_effects = true;
    b.step("compile-fail", "Check that unsafe templates are rejected at compile time").dependOn(&compile_fail.step);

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
            generate.addArg("--utf8-strings");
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
            "benchmarks/performance/adapters/kokow/server.zig",
            "benchmarks/seo.zig",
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
