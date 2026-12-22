const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const kokow = b.dependency("kokow", .{ .target = target, .optimize = optimize });
    const kokob = b.dependency("koko_b", .{ .target = target, .optimize = optimize });
    const idl = b.dependency("koko_idl", .{ .target = b.graph.host, .optimize = .Debug });
    const compiler = idl.artifact("koko-idl");
    const generate_idl = b.addRunArtifact(compiler);
    generate_idl.addArg("generate");
    generate_idl.addArg("--utf8-strings");
    generate_idl.addFileArg(b.path("contracts/health.idl"));
    const contract_file = generate_idl.addOutputFileArg("health.contract.zig");
    const contract = b.createModule(.{ .root_source_file = contract_file, .target = target, .optimize = optimize });

    const watch_compiler_run = b.addRunArtifact(compiler);
    watch_compiler_run.addArg("generate");
    watch_compiler_run.addArg("--utf8-strings");
    watch_compiler_run.addFileArg(b.path("contracts/watch.idl"));
    const watch_contract_file = watch_compiler_run.addOutputFileArg("watch.contract.zig");
    const watch_contract = b.createModule(.{ .root_source_file = watch_contract_file, .target = target, .optimize = optimize });

    const generate_native = b.addSystemCommand(&.{"node"});
    generate_native.addFileArg(kokow.path("tools/codegen/http-mapping.ts"));
    generate_native.addArg("--input");
    generate_native.addFileArg(b.path("contracts/health.http.json"));
    generate_native.addArg("--output");
    const mapping_file = generate_native.addOutputFileArg("health.generated.zig");
    const mapping = b.createModule(.{
        .root_source_file = mapping_file,
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "kokow", .module = kokow.module("kokow") },
            .{ .name = "contract", .module = contract },
        },
    });
    const watch_generate_native = b.addSystemCommand(&.{"node"});
    watch_generate_native.addFileArg(kokow.path("tools/codegen/http-mapping.ts"));
    watch_generate_native.addArg("--input");
    watch_generate_native.addFileArg(b.path("contracts/watch.http.json"));
    watch_generate_native.addArg("--output");
    const watch_mapping_file = watch_generate_native.addOutputFileArg("watch.generated.zig");
    const watch_mapping = b.createModule(.{
        .root_source_file = watch_mapping_file,
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "kokow", .module = kokow.module("kokow") },
            .{ .name = "contract", .module = watch_contract },
        },
    });
    const app = b.addExecutable(.{ .name = "api", .root_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "kokow", .module = kokow.module("kokow") },
            .{ .name = "contract", .module = contract },
            .{ .name = "mapping", .module = mapping },
            .{ .name = "kokob", .module = kokob.module("kokob") },
            .{ .name = "watch_contract", .module = watch_contract },
            .{ .name = "watch_mapping", .module = watch_mapping },
        },
    }) });
    b.installArtifact(app);
    const run = b.addRunArtifact(app);
    run.addPassthruArgs();
    run.step.dependOn(b.getInstallStep());
    b.step("run", "Run the API").dependOn(&run.step);
    const tests = b.addTest(.{ .root_module = app.root_module });
    const run_tests = b.addRunArtifact(tests);
    b.step("test", "Run API tests").dependOn(&run_tests.step);
    const merge_mappings = b.addSystemCommand(&.{"node"});
    merge_mappings.addFileArg(b.path("scripts/merge-mappings.ts"));
    merge_mappings.addArg("--health");
    merge_mappings.addFileArg(b.path("contracts/health.http.json"));
    merge_mappings.addArg("--watch");
    merge_mappings.addFileArg(b.path("contracts/watch.http.json"));
    merge_mappings.addArg("--output");
    const combined_mapping = merge_mappings.addOutputFileArg("api.http.json");
    const generate_client = b.addSystemCommand(&.{"node"});
    generate_client.addFileArg(kokow.path("tools/codegen/openapi-client.ts"));
    generate_client.addArg("--input");
    generate_client.addFileArg(combined_mapping);
    generate_client.addArg("--openapi");
    const openapi_file = generate_client.addOutputFileArg("api.openapi.json");
    generate_client.addArg("--client");
    const client_file = generate_client.addOutputFileArg("api.ts");
    const generate_health_client = b.addSystemCommand(&.{"node"});
    generate_health_client.addFileArg(kokow.path("tools/codegen/openapi-client.ts"));
    generate_health_client.addArg("--input");
    generate_health_client.addFileArg(b.path("contracts/health.http.json"));
    generate_health_client.addArg("--openapi");
    const health_openapi_file = generate_health_client.addOutputFileArg("health.openapi.json");
    generate_health_client.addArg("--client");
    const health_client_file = generate_health_client.addOutputFileArg("health.ts");
    app.root_module.addAnonymousImport("openapi_document", .{ .root_source_file = openapi_file });
    const publish = b.addUpdateSourceFiles();
    publish.addCopyFileToSource(contract_file, "generated/health.contract.zig");
    publish.addCopyFileToSource(mapping_file, "generated/health.generated.zig");
    publish.addCopyFileToSource(health_openapi_file, "generated/health.openapi.json");
    publish.addCopyFileToSource(health_client_file, "generated/health.ts");
    publish.addCopyFileToSource(client_file, "generated/api.ts");
    publish.addCopyFileToSource(openapi_file, "generated/api.openapi.json");
    publish.addCopyFileToSource(watch_contract_file, "generated/watch.contract.zig");
    publish.addCopyFileToSource(watch_mapping_file, "generated/watch.generated.zig");
    b.step("generate", "Generate contracts and clients").dependOn(&publish.step);
}
