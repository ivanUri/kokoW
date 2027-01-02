//! KokoW public API. This file is a compatibility facade only; implementations
//! live in the subsystem entry points below.
const std = @import("std");
pub const http = @import("http/root.zig");
pub const routing = @import("routing/routing.zig");
pub const router = routing;
pub const middleware = @import("middleware/middleware.zig");
pub const application = @import("core/application.zig");
pub const runtime_server = @import("runtime/server.zig");
pub const server = struct {
    pub const Options = runtime_server.Options;
    pub const Dispatcher = runtime_server.Dispatcher;
    pub const ShutdownController = runtime_server.ShutdownController;

    fn dispatchApp(context: *anyopaque, allocator: std.mem.Allocator, request: http.Request, token: *const runtime.cancellation.Token, request_deadline: *const runtime.deadline.Deadline, io: ?std.Io) http.Response {
        const app: *const application.App = @ptrCast(@alignCast(context));
        return app.handleWithRuntime(allocator, request, token, request_deadline, io);
    }

    fn dispatcher(app: *const application.App) runtime_server.Dispatcher {
        return .{ .context = @ptrCast(@constCast(app)), .dispatch = dispatchApp };
    }

    pub fn handleOne(app: application.App, allocator: std.mem.Allocator, input: *std.Io.Reader, output: *std.Io.Writer, options: Options) !void {
        return runtime_server.handleOne(dispatcher(&app), allocator, input, output, options);
    }

    pub fn handleOneWithIo(io: ?std.Io, app: application.App, allocator: std.mem.Allocator, input: *std.Io.Reader, output: *std.Io.Writer, options: Options) !void {
        return runtime_server.handleOneWithIo(io, dispatcher(&app), allocator, input, output, options);
    }

    pub fn handleConnectionWithIo(io: ?std.Io, app: application.App, allocator: std.mem.Allocator, input: *std.Io.Reader, output: *std.Io.Writer, options: Options) !void {
        return runtime_server.handleConnectionWithIo(io, dispatcher(&app), allocator, input, output, options);
    }

    pub fn serve(io: std.Io, allocator: std.mem.Allocator, address: std.Io.net.IpAddress, app: application.App, options: Options) !void {
        return runtime_server.serve(io, allocator, address, dispatcher(&app), options);
    }

    pub fn serveWithShutdown(io: std.Io, allocator: std.mem.Allocator, address: std.Io.net.IpAddress, app: application.App, options: Options, shutdown: *ShutdownController) !void {
        return runtime_server.serveWithShutdown(io, allocator, address, dispatcher(&app), options, shutdown);
    }
};
pub const runtime = @import("runtime/root.zig");
pub const core = @import("core/core.zig");
pub const services = @import("services/services.zig");
pub const contract = @import("contract/root.zig");
pub const security = @import("security/root.zig");
pub const web = @import("web/root.zig");
pub const observability = @import("observability/root.zig");
pub const integrations = @import("integrations/root.zig");
pub const database = integrations.database;
pub const testing = @import("testing/root.zig");

pub const Request = http.Request;
pub const Response = http.Response;
pub const Method = http.Method;
pub const Status = http.Status;
pub const Header = http.Header;
pub const App = application.App;
pub const Route = routing.Route;
pub const Group = routing.Group;
pub const group = routing.group;
pub const QueryParams = routing.QueryParams;
pub const QueryRange = routing.QueryRange;
pub const RouteIndex = routing.RouteIndex;
pub const Cookie = http.Cookie;
pub const sse = http.sse;
pub const Violation = http.Violation;
pub const validation = http.validation;
pub const Operation = http.Operation;
pub const describe = http.operation.describe;
pub const jwt = security.jwt;
pub const compression = web.compression;
pub const logger = middleware.logger;
pub const Scheduler = @import("runtime/scheduler.zig").Scheduler;
pub const Context = middleware.Context;
pub const Next = middleware.Next;
pub const Handler = middleware.Handler;
pub const Middleware = middleware.Middleware;
pub const CancellationToken = runtime.cancellation.Token;
pub const Deadline = runtime.deadline.Deadline;
pub const RequestScope = runtime.transport.RequestScope;
pub const HealthState = runtime.health.State;
pub const ObservabilityHooks = observability.events.Hooks;
pub const Metrics = observability.events.Metrics;
pub const StructuredLogWriter = observability.structured.Writer;
pub const TestClient = testing.TestClient;
pub const TestResponse = testing.TestResponse;
pub const ApplicationBuilder = core.builder.Builder;
pub const Runtime = core.builder.Runtime;
pub const Application = core.high_level.Application;
pub const RouteGroup = core.high_level.RouteGroup;
pub const ApplicationOptions = core.high_level.Options;
pub const CorsPolicy = http.CorsPolicy;
pub const AppConfig = core.config.Config;
pub const env = core.env;
pub const Module = core.module.Definition;
pub const LifecycleHook = core.lifecycle.Hook;
pub const Template = web.template.Template;
pub const TrustedHtml = web.template.TrustedHtml;
pub const SafeUrl = web.template.SafeUrl;

pub const DatabaseSetup = struct {
    database: *database.Database,
    migrations: []const database.Migration = &.{},
    seed: ?*const fn (*database.Database) anyerror!void = null,
    /// Applications can disable preparation when schema changes are executed
    /// by a release job before the serving process starts.
    migrate_on_start: bool = true,
};

/// Installs an application-owned database as a typed service and lifecycle
/// resource. Migrations and seed run after the pool has connected and before
/// the runtime is allowed to serve traffic.
pub fn installDatabase(app: *Application, setup: *DatabaseSetup) !void {
    try setup.database.install(&app.builder);
    // Lets a `migrate` command find the migrations without serving.
    try app.provide(DatabaseSetup, setup);
    if (setup.migrations.len != 0 or setup.seed != null) {
        try app.addLifecycleHook(.{
            .name = "database.prepare",
            .context = @ptrCast(setup),
            .start = startDatabasePreparation,
        });
    }
}

fn startDatabasePreparation(context: *anyopaque) !void {
    const setup: *DatabaseSetup = @ptrCast(@alignCast(context));
    if (setup.migrate_on_start and setup.migrations.len != 0) _ = try setup.database.migrate(setup.migrations);
    if (setup.seed) |seed| try seed(setup.database);
}

/// Registers safe liveness/readiness endpoints backed by the same health state
/// that the native server updates during startup, drain and shutdown.
pub fn mountHealthProbes(app: *Application, state: *HealthState) !void {
    try app.withHealthState(state);
    try app.get("/live", healthLive);
    try app.get("/ready", healthReady);
}

/// Registers a bounded Prometheus-compatible metrics response and connects
/// the same counters to the high-level server runtime.
pub fn mountMetricsEndpoint(app: *Application, metrics: *Metrics) !void {
    try app.provide(Metrics, metrics);
    app.withMetrics(metrics);
    try app.get("/metrics", metricsHandler);
}

fn healthLive(ctx: *Context) !Response {
    const state = ctx.service(HealthState) orelse return Response.text("unavailable").withStatus(.service_unavailable);
    return runtime.health.liveness(state);
}

fn healthReady(ctx: *Context) !Response {
    const state = ctx.service(HealthState) orelse return Response.text("not ready").withStatus(.service_unavailable);
    return runtime.health.readiness(state);
}

fn metricsHandler(ctx: *Context) !Response {
    const metrics = ctx.service(Metrics) orelse return Response.text("metrics unavailable").withStatus(.service_unavailable);
    const snapshot = metrics.snapshot();
    const body = try std.fmt.allocPrint(
        ctx.allocator,
        "# TYPE kokow_requests_total counter\n" ++
            "kokow_requests_total {d}\n" ++
            "# TYPE kokow_responses_total counter\n" ++
            "kokow_responses_2xx_total {d}\n" ++
            "kokow_responses_3xx_total {d}\n" ++
            "kokow_responses_4xx_total {d}\n" ++
            "kokow_responses_5xx_total {d}\n" ++
            "# TYPE kokow_request_duration_nanoseconds_total counter\n" ++
            "kokow_request_duration_nanoseconds_total {d}\n" ++
            "# TYPE kokow_active_connections gauge\n" ++
            "kokow_active_connections {d}\n" ++
            "# TYPE kokow_queued_tasks gauge\n" ++
            "kokow_queued_tasks {d}\n" ++
            "# TYPE kokow_queue_rejections_total counter\n" ++
            "kokow_queue_rejections_total {d}\n" ++
            "# TYPE kokow_timeouts_total counter\n" ++
            "kokow_timeouts_total {d}\n",
        .{
            snapshot.requests,
            snapshot.status_2xx,
            snapshot.status_3xx,
            snapshot.status_4xx,
            snapshot.status_5xx,
            snapshot.total_duration_ns,
            snapshot.active_connections,
            snapshot.queued_tasks,
            snapshot.queue_rejections,
            snapshot.timeouts,
        },
    );
    return .{ .content_type = "text/plain; version=0.0.4; charset=utf-8", .body = body };
}

/// Serves an API explorer at `path` for the document of `app.serveOpenApi`. It
/// can call every route, so do not expose it where that is unwanted.
pub fn serveDocs(app: *Application, path: []const u8) !void {
    try app.describe(.GET, path, web.explorer.handler, .{ .hidden = true });
}

/// Mounts the opt-in OpenAPI explorer through the canonical web asset handler.
/// This stable-root helper keeps the core module independent from `web` while
/// exposing a one-call setup for high-level applications.
pub fn mountApiDocs(app: *Application, comptime options: web.api_docs.Options) !void {
    const serve = web.api_docs.handler(options);
    inline for (web.api_docs.paths) |path| try app.get(path, serve);
}

test {
    _ = http;
    _ = routing;
    _ = application;
    _ = server;
    _ = runtime_server;
    _ = middleware;
    _ = runtime;
    _ = core;
    _ = services;
    _ = contract;
    _ = security;
    _ = web;
    _ = observability;
    _ = integrations;
    _ = database;
    _ = testing;
    _ = core.builder;
    _ = env;
    _ = logger;
    _ = Scheduler;
}

test "the explorer is served and stays out of the API document" {
    var app = try Application.init(std.testing.allocator);
    defer app.deinit();
    try app.use(logger.middleware);
    try app.serveOpenApi(.{});
    try serveDocs(&app, "/docs");
    var built = try app.build();
    defer built.deinit() catch unreachable;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const page = built.app.handle(arena.allocator(), try http.Request.init(.GET, "/docs", &.{}, ""));
    try std.testing.expectEqualStrings("text/html; charset=utf-8", page.content_type);
    const script = built.app.handle(arena.allocator(), try http.Request.init(.GET, "/docs?app.js", &.{}, ""));
    try std.testing.expectEqualStrings("text/javascript; charset=utf-8", script.content_type);
    const document = built.app.handle(arena.allocator(), try http.Request.init(.GET, "/openapi.json", &.{}, ""));
    try std.testing.expect(std.mem.find(u8, document.body, "/docs") == null);
}

test "stable root mounts opt-in OpenAPI explorer routes" {
    var app = try Application.init(std.testing.allocator);
    defer app.deinit();
    try mountApiDocs(&app, .{ .openapi = "{}", .javascript = "js", .stylesheet = "css", .attribution = "license" });

    var built = try app.build();
    defer built.deinit() catch unreachable;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const docs = built.app.handle(arena.allocator(), try http.Request.init(.GET, "/docs", &.{}, ""));
    try std.testing.expectEqual(http.Status.ok, docs.status);
    const openapi = built.app.handle(arena.allocator(), try http.Request.init(.GET, "/openapi.json", &.{}, ""));
    try std.testing.expectEqualStrings("{}", openapi.body);
    const unknown = built.app.handle(arena.allocator(), try http.Request.init(.GET, "/docs/unknown", &.{}, ""));
    try std.testing.expectEqual(http.Status.not_found, unknown.status);
}

test "stable root mounts health probes over the runtime health state" {
    var state = HealthState{};
    var app = try Application.init(std.testing.allocator);
    defer app.deinit();
    try mountHealthProbes(&app, &state);
    var built = try app.build();
    defer built.deinit() catch unreachable;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const live = built.app.handle(arena.allocator(), try Request.init(.GET, "/live", &.{}, ""));
    const ready = built.app.handle(arena.allocator(), try Request.init(.GET, "/ready", &.{}, ""));
    try std.testing.expectEqual(Status.ok, live.status);
    try std.testing.expectEqual(Status.service_unavailable, ready.status);
    state.markReady();
    const now_ready = built.app.handle(arena.allocator(), try Request.init(.GET, "/ready", &.{}, ""));
    try std.testing.expectEqual(Status.ok, now_ready.status);
}

test "stable root installs database lifecycle, migrations and seed" {
    const Fake = struct {
        opens: usize = 0,
        closes: usize = 0,
        executes: usize = 0,
        recorded: usize = 0,
        seeds: usize = 0,

        fn connect(context: *anyopaque, _: std.mem.Allocator) !*anyopaque {
            const fake: *@This() = @ptrCast(@alignCast(context));
            fake.opens += 1;
            return context;
        }

        fn close(context: *anyopaque, _: *anyopaque) !void {
            const fake: *@This() = @ptrCast(@alignCast(context));
            fake.closes += 1;
        }

        fn execute(context: *anyopaque, _: *anyopaque, _: database.Query) !database.ExecResult {
            const fake: *@This() = @ptrCast(@alignCast(context));
            fake.executes += 1;
            return .{};
        }

        fn query(_: *anyopaque, _: *anyopaque, _: database.Query, _: *database.Result) !void {}
        fn begin(_: *anyopaque, _: *anyopaque) !void {}
        fn commit(_: *anyopaque, _: *anyopaque) !void {}
        fn rollback(_: *anyopaque, _: *anyopaque) !void {}
        fn current(_: *anyopaque, _: *anyopaque) !?u64 {
            return 0;
        }

        fn record(context: *anyopaque, _: *anyopaque, _: u64, _: []const u8) !void {
            const fake: *@This() = @ptrCast(@alignCast(context));
            fake.recorded += 1;
        }

        fn seed(db: *database.Database) !void {
            const fake: *@This() = @ptrCast(@alignCast(db.driver.context));
            fake.seeds += 1;
        }
    };

    var fake = Fake{};
    const driver = database.Driver{
        .name = "high-level-test",
        .context = &fake,
        .connect = Fake.connect,
        .close = Fake.close,
        .execute = Fake.execute,
        .query = Fake.query,
        .begin = Fake.begin,
        .commit = Fake.commit,
        .rollback = Fake.rollback,
        .current_migration = Fake.current,
        .record_migration = Fake.record,
    };
    var db = try database.Database.init(std.testing.allocator, driver, 1, 2);
    defer db.deinit() catch unreachable;
    var setup = DatabaseSetup{
        .database = &db,
        .migrations = &.{.{ .version = 1, .name = "init", .up_sql = "CREATE TABLE test_table (id INT)" }},
        .seed = Fake.seed,
    };
    var app = try Application.init(std.testing.allocator);
    defer app.deinit();
    try installDatabase(&app, &setup);
    var built = try app.build();
    defer built.deinit() catch unreachable;
    try built.start();

    try std.testing.expectEqual(@as(usize, 1), fake.opens);
    try std.testing.expectEqual(@as(usize, 1), fake.executes);
    try std.testing.expectEqual(@as(usize, 1), fake.recorded);
    try std.testing.expectEqual(@as(usize, 1), fake.seeds);
    try std.testing.expectEqual(@as(?*database.Database, &db), built.services.?.resolve(database.Database));
    try built.shutdown();

    // Release-owned migrations still start the pool but do not mutate schema
    // during the serving runtime.
    setup.migrate_on_start = false;
    setup.seed = null;
    var release_app = try Application.init(std.testing.allocator);
    defer release_app.deinit();
    try installDatabase(&release_app, &setup);
    var release_runtime = try release_app.build();
    defer release_runtime.deinit() catch unreachable;
    try release_runtime.start();
    defer release_runtime.shutdown() catch unreachable;
    try std.testing.expectEqual(@as(usize, 2), fake.opens);
    try std.testing.expectEqual(@as(usize, 1), fake.executes);
    try std.testing.expectEqual(@as(usize, 1), fake.recorded);
}

test "stable root mounts metrics endpoint over canonical counters" {
    var metrics = Metrics{};
    metrics.observe(200, 12);
    metrics.observe(503, 8);
    var app = try Application.init(std.testing.allocator);
    defer app.deinit();
    try mountMetricsEndpoint(&app, &metrics);
    var built = try app.build();
    defer built.deinit() catch unreachable;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const response = built.app.handle(arena.allocator(), try Request.init(.GET, "/metrics", &.{}, ""));
    try std.testing.expectEqual(Status.ok, response.status);
    try std.testing.expectEqualStrings("text/plain; version=0.0.4; charset=utf-8", response.content_type);
    try std.testing.expect(std.mem.find(u8, response.body, "kokow_requests_total 2") != null);
    try std.testing.expect(std.mem.find(u8, response.body, "kokow_responses_5xx_total 1") != null);
}
