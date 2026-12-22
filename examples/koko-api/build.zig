const std = @import("std");

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const framework = b.dependency("kokow", .{ .target = target, .optimize = optimize });
    const pg_root = b.option([]const u8, "pg-root", "PostgreSQL installation root");
    const windows = target.result.os.tag == .windows;
    const default_root = if (windows) "C:/Program Files/PostgreSQL/15" else "/usr";
    const pg_include = b.option([]const u8, "pg-include", "Directory containing libpq-fe.h") orelse
        if (pg_root != null or windows) b.pathJoin(&.{ pg_root orelse default_root, "include" }) else "/usr/include/postgresql";
    const pg_lib = b.option([]const u8, "pg-lib", "Directory containing the libpq library") orelse
        if (pg_root != null or windows) b.pathJoin(&.{ pg_root orelse default_root, "lib" }) else null;

    const c_translate = b.addTranslateC(.{
        .root_source_file = .{ .cwd_relative = b.pathJoin(&.{ pg_include, "libpq-fe.h" }) },
        .target = target,
        .optimize = optimize,
    });
    c_translate.addIncludePath(.{ .cwd_relative = pg_include });

    const postgres = b.createModule(.{
        .root_source_file = b.path("../../src/integrations/postgres.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "kokow", .module = framework.module("kokow") },
            .{ .name = "c", .module = c_translate.createModule() },
        },
    });
    postgres.addIncludePath(.{ .cwd_relative = pg_include });
    if (pg_lib) |path| postgres.addLibraryPath(.{ .cwd_relative = path });
    postgres.linkSystemLibrary(if (windows) "libpq" else "pq", .{ .use_pkg_config = .no });

    const idl = b.dependency("koko_idl", .{ .target = b.graph.host, .optimize = .Debug });
    const compiler = idl.artifact("koko-idl");
    const generate_contract = b.addRunArtifact(compiler);
    generate_contract.addArg("generate");
    generate_contract.addArg("--utf8-strings");
    generate_contract.addFileArg(b.path("contracts/items.idl"));
    const contract_source = generate_contract.addOutputFileArg("items.contract.zig");
    const contract = b.createModule(.{ .root_source_file = contract_source, .target = target, .optimize = optimize });
    const generate_mapping = b.addSystemCommand(&.{"node"});
    generate_mapping.addFileArg(framework.path("tools/codegen/http-mapping.ts"));
    generate_mapping.addArg("--input");
    generate_mapping.addFileArg(b.path("contracts/items.http.json"));
    generate_mapping.addArg("--output");
    const mapping_source = generate_mapping.addOutputFileArg("items.generated.zig");
    const mapping = b.createModule(.{
        .root_source_file = mapping_source,
        .target = target,
        .optimize = optimize,
        .imports = &.{ .{ .name = "kokow", .module = framework.module("kokow") }, .{ .name = "contract", .module = contract } },
    });

    const app = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "kokow", .module = framework.module("kokow") }},
    });
    app.addImport("postgres", postgres);
    app.addImport("contract", contract);
    app.addImport("mapping", mapping);
    const generate_client = b.addSystemCommand(&.{"node"});
    generate_client.addFileArg(framework.path("tools/codegen/openapi-client.ts"));
    generate_client.addArg("--input");
    generate_client.addFileArg(b.path("contracts/items.http.json"));
    generate_client.addArg("--openapi");
    const openapi = generate_client.addOutputFileArg("items.openapi.json");
    generate_client.addArg("--client");
    const client = generate_client.addOutputFileArg("items.ts");
    const with_api_docs = b.option(bool, "with-api-docs", "Embed local Swagger UI assets (npm ci --ignore-scripts first)") orelse false;
    const options = b.addOptions();
    options.addOption(bool, "with_api_docs", with_api_docs);
    app.addOptions("api_build_options", options);
    if (with_api_docs) {
        app.addAnonymousImport("api-openapi-json", .{ .root_source_file = openapi });
        const dir = "node_modules/swagger-ui-dist/";
        app.addAnonymousImport("api-swagger-js", .{ .root_source_file = b.path(dir ++ "swagger-ui-bundle.js") });
        app.addAnonymousImport("api-swagger-css", .{ .root_source_file = b.path(dir ++ "swagger-ui.css") });
        app.addAnonymousImport("api-swagger-license", .{ .root_source_file = b.path(dir ++ "LICENSE") });
        app.addAnonymousImport("api-swagger-notice", .{ .root_source_file = b.path(dir ++ "NOTICE") });
        app.addAnonymousImport("api-swagger-bundle-license", .{ .root_source_file = b.path(dir ++ "swagger-ui-bundle.js.LICENSE.txt") });
    }

    const publish = b.addUpdateSourceFiles();
    publish.addCopyFileToSource(openapi, "generated/items.openapi.json");
    publish.addCopyFileToSource(client, "generated/items.ts");
    b.step("generate", "Generate Koko API OpenAPI document and SDK").dependOn(&publish.step);
    const exe = b.addExecutable(.{ .name = "koko-api", .root_module = app });
    b.installArtifact(exe);
    const run = b.addRunArtifact(exe);
    run.addPassthruArgs();
    b.step("run", "Run the PostgreSQL-backed Koko API").dependOn(&run.step);

    const tests = b.addTest(.{ .root_module = app });
    const run_tests = b.addRunArtifact(tests);
    const test_step = b.step("test", "Run Koko API tests");
    test_step.dependOn(&run_tests.step);
    const driver_tests = b.addTest(.{ .root_module = postgres });
    const run_driver_tests = b.addRunArtifact(driver_tests);
    test_step.dependOn(&run_driver_tests.step);
}
