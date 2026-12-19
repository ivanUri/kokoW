//! Opt-in, same-origin Swagger UI integration. The caller supplies generated
//! OpenAPI bytes and a pinned browser distribution; no renderer ships in core.
const std = @import("std");
const assets = @import("assets.zig");
const http = @import("../http/root.zig");
const context = @import("../middleware/context.zig");
const chain = @import("../middleware/chain.zig");

pub const paths = [_][]const u8{
    "/docs",
    "/openapi.json",
    "/docs/swagger-ui.css",
    "/docs/swagger-ui-bundle.js",
    "/docs/init.js",
    "/docs/third-party.txt",
};

pub const Options = struct {
    openapi: []const u8,
    javascript: []const u8,
    stylesheet: []const u8,
    attribution: []const u8,
    try_it_out: enum { disabled, read_only } = .disabled,
};

const page =
    \\<!doctype html>
    \\<html lang="en">
    \\<head>
    \\<meta charset="utf-8">
    \\<meta name="viewport" content="width=device-width, initial-scale=1">
    \\<title>API documentation</title>
    \\<link rel="stylesheet" href="/docs/swagger-ui.css">
    \\<script src="/docs/swagger-ui-bundle.js" defer></script>
    \\<script src="/docs/init.js" defer></script>
    \\</head>
    \\<body><div id="swagger-ui"></div>
    \\<noscript>JavaScript is required for the API explorer. <a href="/openapi.json">OpenAPI JSON</a></noscript>
    \\<footer><a href="/openapi.json">OpenAPI JSON</a> · <a href="/docs/third-party.txt">Third-party notices</a></footer>
    \\</body></html>
;
const csp = "default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; " ++
    "img-src 'self' data:; font-src 'self' data:; connect-src 'self'; frame-ancestors 'none'; " ++
    "base-uri 'none'; form-action 'none'";

fn initScript(comptime options: Options) []const u8 {
    const methods = if (options.try_it_out == .read_only) "['get', 'head']" else "[]";
    return "SwaggerUIBundle({dom_id:'#swagger-ui',url:'/openapi.json',deepLinking:true," ++
        "validatorUrl:null,queryConfigEnabled:false,persistAuthorization:false," ++
        "supportedSubmitMethods:" ++ methods ++ "});\n";
}

/// Register this handler on the exact GET paths only. It borrows the static
/// files for the lifetime of the program; the application owns route exposure
/// and authentication. Nothing is installed implicitly.
pub fn handler(comptime options: Options) chain.Handler {
    if (options.openapi.len == 0 or options.javascript.len == 0 or options.stylesheet.len == 0 or options.attribution.len == 0)
        @compileError("API docs require a specification, local Swagger UI assets and distribution notices");
    const bundle = comptime assets.handler(&.{
        .{ .path = paths[0], .content_type = "text/html; charset=utf-8", .bytes = page },
        .{ .path = paths[1], .content_type = "application/json", .bytes = options.openapi },
        .{ .path = paths[2], .content_type = "text/css; charset=utf-8", .bytes = options.stylesheet },
        .{ .path = paths[3], .content_type = "text/javascript; charset=utf-8", .bytes = options.javascript },
        .{ .path = paths[4], .content_type = "text/javascript; charset=utf-8", .bytes = initScript(options) },
        .{ .path = paths[5], .content_type = "text/plain; charset=utf-8", .bytes = options.attribution },
    });
    return struct {
        fn serve(ctx: *context.Context) !http.Response {
            var response = try bundle(ctx);
            if (response.status == .ok and std.mem.eql(u8, ctx.request.path, "/docs")) {
                // Same security headers on HEAD and GET. Static literals
                // own their storage through response serialization.
                response.headers = &.{
                    .{ .name = "cache-control", .value = "no-store" },
                    .{ .name = "x-content-type-options", .value = "nosniff" },
                    .{ .name = "content-security-policy", .value = csp },
                    .{ .name = "referrer-policy", .value = "no-referrer" },
                    .{ .name = "x-robots-tag", .value = "noindex, nofollow" },
                };
            }
            return response;
        }
    }.serve;
}

test "documentation request execution is off by default and read-only by opt-in" {
    const options: Options = .{ .openapi = "{}", .javascript = "js", .stylesheet = "css", .attribution = "license" };
    try std.testing.expect(std.mem.find(u8, initScript(options), "supportedSubmitMethods:[]") != null);
    const read_only = comptime result: {
        var value = options;
        value.try_it_out = .read_only;
        break :result value;
    };
    try std.testing.expect(std.mem.find(u8, initScript(read_only), "supportedSubmitMethods:['get', 'head']") != null);
}

test "docs handler serves only its explicit assets and never executes mutations" {
    const serve = handler(.{ .openapi = "{}", .javascript = "js", .stylesheet = "css", .attribution = "license" });
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var ctx: context.Context = .{
        .allocator = arena.allocator(),
        .request = try http.Request.init(.GET, "/docs", &.{}, ""),
    };
    const html = try serve(&ctx);
    try std.testing.expectEqual(http.Status.ok, html.status);
    try std.testing.expect(std.mem.find(u8, html.body, "/docs/init.js") != null);
    var has_csp = false;
    for (html.headers) |header| {
        if (std.mem.eql(u8, header.name, "content-security-policy")) has_csp = true;
    }
    try std.testing.expect(has_csp);
    ctx.request = try http.Request.init(.GET, "/openapi.json", &.{}, "");
    try std.testing.expectEqualStrings("{}", (try serve(&ctx)).body);
    ctx.request = try http.Request.init(.GET, "/docs/unknown", &.{}, "");
    try std.testing.expectEqual(http.Status.not_found, (try serve(&ctx)).status);
    ctx.request = try http.Request.init(.POST, "/docs", &.{}, "");
    try std.testing.expectEqual(http.Status.method_not_allowed, (try serve(&ctx)).status);
}
