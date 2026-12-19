const std = @import("std");
const w = @import("kokow");
const bench = @import("modules/bench/module.zig");
const items = @import("modules/items/module.zig");
const options = @import("api_build_options");

pub fn build(allocator: std.mem.Allocator, database: *w.database.Database, credentials: *w.security.credentials.Policy, write_policy: *w.security.rate_limit.Policy, health: *w.runtime.health.State, development: bool, api_docs: bool) !w.Runtime {
    var builder = try w.ApplicationBuilder.init(allocator, .{
        .max_body_bytes = 4096,
        .max_workers = 8,
        .queue_capacity = 256,
        .read_timeout_ms = 10000,
        .write_timeout_ms = 10000,
        .shutdown_timeout_ms = 15000,
    });
    errdefer builder.deinit();
    try database.install(&builder);
    try builder.provide(w.security.credentials.Policy, credentials);
    try builder.provide(w.security.rate_limit.Policy, write_policy);
    try builder.provide(w.runtime.health.State, health);
    try builder.addRoute(.{ .method = .GET, .pattern = "/live", .handler = live });
    if (development) try bench.register(&builder);
    try items.register(&builder);
    if (options.with_api_docs and api_docs) {
        const handler = w.web.api_docs.handler(.{
            .openapi = @embedFile("api-openapi-json"),
            .javascript = @embedFile("api-swagger-js"),
            .stylesheet = @embedFile("api-swagger-css"),
            .attribution = @embedFile("api-swagger-license") ++ "\n\n" ++ @embedFile("api-swagger-notice") ++ "\n\n" ++ @embedFile("api-swagger-bundle-license"),
            .try_it_out = .read_only,
        });
        for (w.web.api_docs.paths) |path|
            try builder.addRoute(.{ .method = .GET, .pattern = path, .handler = handler });
    }

    const runtime = try builder.build();
    builder.deinit();
    return runtime;
}

fn live(ctx: *w.Context) !w.Response {
    const state = ctx.service(w.runtime.health.State) orelse
        return w.Response.text("unavailable").withStatus(.service_unavailable);
    var response = w.runtime.health.liveness(state);
    response.headers = &.{.{ .name = "cache-control", .value = "no-store" }};
    return response;
}
