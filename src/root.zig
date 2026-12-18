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
pub const RouteIndex = routing.RouteIndex;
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
pub const ApplicationBuilder = core.builder.Builder;
pub const Runtime = core.builder.Runtime;
pub const Application = core.high_level.Application;
pub const ApplicationOptions = core.high_level.Options;
pub const AppConfig = core.config.Config;
pub const env = core.env;
pub const Module = core.module.Definition;
pub const LifecycleHook = core.lifecycle.Hook;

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
}
