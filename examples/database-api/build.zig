const std = @import("std");

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const framework = b.dependency("kokow", .{ .target = target, .optimize = optimize });
    const pg_root = b.option([]const u8, "pg-root", "PostgreSQL installation root") orelse "C:/Program Files/PostgreSQL/15";
    const pg_include = b.pathJoin(&.{ pg_root, "include" });
    const pg_lib = b.pathJoin(&.{ pg_root, "lib" });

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
    postgres.addLibraryPath(.{ .cwd_relative = pg_lib });
    postgres.linkSystemLibrary("libpq", .{ .use_pkg_config = .no });

    const app = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "kokow", .module = framework.module("kokow") }},
    });
    app.addImport("postgres", postgres);
    const exe = b.addExecutable(.{ .name = "database-api", .root_module = app });
    b.installArtifact(exe);
    const run = b.addRunArtifact(exe);
    run.addPassthruArgs();
    b.step("run", "Run the PostgreSQL-backed curl API").dependOn(&run.step);

    const tests = b.addTest(.{ .root_module = app });
    const run_tests = b.addRunArtifact(tests);
    b.step("test", "Run database API tests").dependOn(&run_tests.step);
}
