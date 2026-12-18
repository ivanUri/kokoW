//! KokoW public API; transport-independent dispatch plus a std.Io adapter.
pub const http = @import("http.zig");
pub const router = @import("router.zig");
pub const application = @import("app.zig");
pub const server = @import("server.zig");
pub const runtime = struct {
    pub const cancellation = @import("runtime/cancellation.zig");
    pub const concurrent = @import("runtime/concurrent.zig");
    pub const deadline = @import("runtime/deadline.zig");
    pub const http1 = @import("runtime/http1.zig");
    pub const socket = @import("runtime/socket.zig");
    pub const transport = @import("runtime/transport.zig");
};
pub const core = struct {
    pub const config = @import("core/config.zig");
    pub const lifecycle = @import("core/lifecycle.zig");
    pub const module = @import("core/module.zig");
    pub const services = @import("core/services.zig");
    pub const builder = @import("core/builder.zig");
};

pub const Request = http.Request;
pub const Response = http.Response;
pub const Method = http.Method;
pub const Status = http.Status;
pub const Header = http.Header;
pub const App = application.App;
pub const Route = application.Route;
pub const Group = application.Group;
pub const group = application.group;
pub const Context = application.Context;
pub const Next = application.Next;
pub const Handler = application.Handler;
pub const Middleware = application.Middleware;
pub const CancellationToken = runtime.cancellation.Token;
pub const Deadline = runtime.deadline.Deadline;
pub const RequestScope = runtime.transport.RequestScope;
pub const ApplicationBuilder = core.builder.Builder;
pub const Runtime = core.builder.Runtime;
pub const AppConfig = core.config.Config;
pub const Module = core.module.Definition;
pub const LifecycleHook = core.lifecycle.Hook;

test {
    _ = http;
    _ = router;
    _ = application;
    _ = server;
    _ = runtime.cancellation;
    _ = runtime.concurrent;
    _ = runtime.deadline;
    _ = runtime.http1;
    _ = runtime.socket;
    _ = runtime.transport;
    _ = core.config;
    _ = core.lifecycle;
    _ = core.module;
    _ = core.services;
    _ = core.builder;
}
