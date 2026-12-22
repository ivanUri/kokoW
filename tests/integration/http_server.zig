//! Integration coverage for the public compatibility facade and runtime seam.
const std = @import("std");
const w = @import("kokow");

fn hello(_: *w.Context) !w.Response {
    return w.Response.text("hello");
}

fn echo(ctx: *w.Context) !w.Response {
    return .{ .body = ctx.request.body, .headers = &.{.{ .name = "x-echo", .value = "yes" }} };
}

fn invalid(_: *w.Context) !w.Response {
    return .{ .body = "unsafe", .headers = &.{.{ .name = "x-invalid", .value = "injected\r\nX-Bad: yes" }} };
}

fn requestID(ctx: *w.Context) !w.Response {
    return w.Response.text(ctx.request_id);
}

fn traceID(ctx: *w.Context) !w.Response {
    return w.Response.text(ctx.trace_id);
}

const DispatcherFixture = struct {
    fn app() !w.App {
        return w.App.init(&.{.{ .method = .GET, .pattern = "/hello", .handler = hello }}, &.{});
    }
};

fn wireApp() !w.App {
    return w.App.init(&.{
        .{ .method = .GET, .pattern = "/", .handler = hello },
        .{ .method = .POST, .pattern = "/echo", .handler = echo },
        .{ .method = .GET, .pattern = "/invalid", .handler = invalid },
    }, &.{});
}

fn expectWire(raw: []const u8, options: w.server.Options, expected: []const []const u8, absent: ?[]const u8) !void {
    const app = try wireApp();
    var input = std.Io.Reader.fixed(raw);
    var output = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer output.deinit();
    try w.server.handleOne(app, std.testing.allocator, &input, &output.writer, options);
    for (expected) |part| try std.testing.expect(std.mem.find(u8, output.written(), part) != null);
    if (absent) |part| try std.testing.expect(std.mem.find(u8, output.written(), part) == null);
}

test "HTTP wire preserves GET HEAD and not-found behavior" {
    try expectWire("GET / HTTP/1.1\r\nHost: localhost\r\n\r\n", .{}, &.{ "200 OK", "connection: close", "content-length: 5", "\r\n\r\nhello" }, null);
    try expectWire("HEAD / HTTP/1.1\r\nHost: localhost\r\n\r\n", .{}, &.{ "200 OK", "content-length: 5" }, "\r\n\r\nhello");
    try expectWire("GET /missing HTTP/1.1\r\nHost: localhost\r\n\r\n", .{}, &.{"404 Not Found"}, null);
}

test "HTTP wire bounds fixed and chunked request bodies" {
    try expectWire("POST /echo HTTP/1.1\r\nHost: localhost\r\nContent-Length: 3\r\n\r\nABC", .{}, &.{ "200 OK", "x-echo: yes", "\r\n\r\nABC" }, null);
    try expectWire("POST /echo HTTP/1.1\r\nHost: localhost\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nABC\r\n0\r\n\r\n", .{}, &.{ "200 OK", "x-echo: yes", "\r\n\r\nABC" }, null);
    try expectWire("POST /echo HTTP/1.1\r\nHost: localhost\r\nContent-Length: 3\r\n\r\nABC", .{ .max_body_bytes = 2 }, &.{"413"}, "ABC");
    try expectWire("POST /echo HTTP/1.1\r\nHost: localhost\r\nContent-Length: 5\r\n\r\nABC", .{}, &.{"400"}, "ABC");
}

test "HTTP wire rejects ambiguity invalid host and unsafe response headers" {
    try expectWire("POST /echo HTTP/1.1\r\nHost: localhost\r\nContent-Length: 3\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n", .{}, &.{"400"}, null);
    try expectWire("GET / HTTP/1.1\r\n\r\n", .{}, &.{"400"}, null);
    try expectWire("GET / HTTP/1.1\r\nHost: a\r\nHost: b\r\n\r\n", .{}, &.{"400"}, null);
    try expectWire("GET /invalid HTTP/1.1\r\nHost: localhost\r\n\r\n", .{}, &.{"500"}, "X-Bad");
}

test "runtime options map config limits" {
    const options = w.server.Options.fromConfig(.{ .max_body_bytes = 128, .max_headers = 4, .max_response_headers = 3, .max_connections = 2, .max_workers = 2, .queue_capacity = 8, .read_timeout_ms = 10, .write_timeout_ms = 20 });
    try options.validate();
    try std.testing.expectEqual(@as(usize, 128), options.max_body_bytes);
    try std.testing.expectEqual(@as(?u64, 10), options.request_timeout_ms);
    try std.testing.expectEqual(@as(?u64, 20), options.write_timeout_ms);
    try std.testing.expectError(error.InvalidHeaderLimit, (w.server.Options{ .max_headers = w.runtime.server.max_headers + 1 }).validate());
}

test "public server facade dispatches a request" {
    const app = try DispatcherFixture.app();
    var input = std.Io.Reader.fixed("GET /hello HTTP/1.1\r\nHost: localhost\r\n\r\n");
    var output = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer output.deinit();
    try w.server.handleOne(app, std.testing.allocator, &input, &output.writer, .{});
    try std.testing.expect(std.mem.find(u8, output.written(), "200 OK") != null);
    try std.testing.expect(std.mem.find(u8, output.written(), "hello") != null);
}

test "request instrumentation returns an id and records metrics without query data" {
    const app = try w.App.init(&.{.{ .method = .GET, .pattern = "/trace", .handler = requestID }}, &.{});
    var metrics = w.Metrics{};
    var hooks = w.ObservabilityHooks{ .metrics = &metrics };
    var input = std.Io.Reader.fixed("GET /trace?token=secret HTTP/1.1\r\nHost: localhost\r\n\r\n");
    var output = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer output.deinit();
    try w.server.handleOne(app, std.testing.allocator, &input, &output.writer, .{ .observability = &hooks });
    try std.testing.expect(std.mem.find(u8, output.written(), "x-request-id: req-") != null);
    try std.testing.expect(std.mem.find(u8, output.written(), "token=secret") == null);
    const snapshot = metrics.snapshot();
    try std.testing.expectEqual(@as(u64, 1), snapshot.requests);
    try std.testing.expectEqual(@as(u64, 1), snapshot.status_2xx);
}

test "valid traceparent reaches the application context" {
    const app = try w.App.init(&.{.{ .method = .GET, .pattern = "/trace", .handler = traceID }}, &.{});
    var input = std.Io.Reader.fixed("GET /trace HTTP/1.1\r\nHost: localhost\r\ntraceparent: 00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01\r\n\r\n");
    var output = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer output.deinit();
    try w.server.handleOne(app, std.testing.allocator, &input, &output.writer, .{});
    try std.testing.expect(std.mem.find(u8, output.written(), "4bf92f3577b34da6a3ce929d0e0e4736") != null);
}

test "named wildcard routes reverse-generate and automatic OPTIONS advertises Allow" {
    const handler = struct {
        fn run(ctx: *w.Context) !w.Response {
            return w.Response.text(ctx.param("path") orelse "missing");
        }
    }.run;
    const routes = [_]w.Route{
        .{ .method = .GET, .pattern = "/assets/*path", .handler = handler, .name = "asset" },
    };
    var app = try w.App.init(&routes, &.{});
    app = try app.withCors(.{ .allow_origin = "https://example.test", .allow_methods = "GET, OPTIONS", .allow_headers = "X-Client", .max_age_seconds = 600 });

    var values: w.routing.Params = .{};
    values.values[0] = .{ .name = "path", .value = "css/app.css" };
    values.len = 1;
    const generated = try app.urlFor(std.testing.allocator, "asset", values);
    defer std.testing.allocator.free(generated);
    try std.testing.expectEqualStrings("/assets/css/app.css", generated);

    var options_input = std.Io.Reader.fixed("OPTIONS /assets/css/app.css HTTP/1.1\r\nHost: localhost\r\nOrigin: https://example.test\r\nAccess-Control-Request-Method: GET\r\nAccess-Control-Request-Headers: X-Client\r\n\r\n");
    var options_output = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer options_output.deinit();
    try w.server.handleOne(app, std.testing.allocator, &options_input, &options_output.writer, .{});
    try std.testing.expect(std.mem.find(u8, options_output.written(), "204 No Content") != null);
    try std.testing.expect(std.mem.find(u8, options_output.written(), "allow: GET, HEAD, OPTIONS") != null);
    try std.testing.expect(std.mem.find(u8, options_output.written(), "access-control-allow-origin: https://example.test") != null);
    try std.testing.expect(std.mem.find(u8, options_output.written(), "access-control-max-age: 600") != null);

    var request_input = std.Io.Reader.fixed("GET /assets/css/app.css HTTP/1.1\r\nHost: localhost\r\nOrigin: https://example.test\r\n\r\n");
    var request_output = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer request_output.deinit();
    try w.server.handleOne(app, std.testing.allocator, &request_input, &request_output.writer, .{});
    try std.testing.expect(std.mem.find(u8, request_output.written(), "css/app.css") != null);
    try std.testing.expect(std.mem.find(u8, request_output.written(), "access-control-allow-origin: https://example.test") != null);
}

test "keep alive and explicit close remain bounded" {
    const app = try DispatcherFixture.app();
    var input = std.Io.Reader.fixed(
        "GET /hello HTTP/1.1\r\nHost: localhost\r\n\r\n" ++
            "GET /hello HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n",
    );
    var output = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer output.deinit();
    try w.server.handleConnectionWithIo(null, app, std.testing.allocator, &input, &output.writer, .{ .max_requests_per_connection = 2 });
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, output.written(), "200 OK"));
}

const StreamState = struct {
    fn write(_: *anyopaque, writer: *std.Io.Writer) !void {
        try writer.writeAll("hello");
    }
};

fn streaming(_: *w.Context) !w.Response {
    return w.Response.streaming("text/plain", .{ .context = undefined, .write = StreamState.write });
}

test "streaming response uses HTTP/1 chunked framing" {
    const app = try w.App.init(&.{.{ .method = .GET, .pattern = "/stream", .handler = streaming }}, &.{});
    var input = std.Io.Reader.fixed("GET /stream HTTP/1.1\r\nHost: localhost\r\n\r\n");
    var output = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer output.deinit();
    try w.server.handleOne(app, std.testing.allocator, &input, &output.writer, .{});
    try std.testing.expect(std.mem.find(u8, output.written(), "transfer-encoding: chunked") != null);
    try std.testing.expect(std.mem.find(u8, output.written(), "hello") != null);
}

const TemplateStreamPage = w.Template("abcdefghijklmnopqrstuvwxyz0123456789", struct {});

fn templateStreaming(_: *w.Context) !w.Response {
    return TemplateStreamPage.streaming(std.testing.allocator, .{});
}

test "template streaming flushes multiple bounded chunks" {
    const app = try w.App.init(&.{.{ .method = .GET, .pattern = "/template-stream", .handler = templateStreaming }}, &.{});
    var input = std.Io.Reader.fixed("GET /template-stream HTTP/1.1\r\nHost: localhost\r\n\r\n");
    var output = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer output.deinit();
    try w.server.handleOne(app, std.testing.allocator, &input, &output.writer, .{});
    try std.testing.expect(std.mem.find(u8, output.written(), "transfer-encoding: chunked") != null);
    try std.testing.expect(std.mem.count(u8, output.written(), "10\r\n") >= 2);
}

const OwnedStreamState = struct {
    writes: usize = 0,
    releases: usize = 0,

    fn write(context: *anyopaque, writer: *std.Io.Writer) !void {
        const state: *OwnedStreamState = @ptrCast(@alignCast(context));
        state.writes += 1;
        try writer.writeAll("owned");
    }

    fn release(context: *anyopaque) void {
        const state: *OwnedStreamState = @ptrCast(@alignCast(context));
        state.releases += 1;
    }
};

fn ownedStreaming(ctx: *w.Context) !w.Response {
    const state = ctx.service(OwnedStreamState) orelse return error.MissingStreamState;
    return w.Response.streaming("text/plain", .{
        .context = @ptrCast(state),
        .write = OwnedStreamState.write,
        .deinit = OwnedStreamState.release,
    });
}

test "streaming releases exactly once on HEAD and writer failure" {
    var state = OwnedStreamState{};
    var registry = w.services.Registry.init(std.testing.allocator);
    defer registry.deinit();
    try registry.provide(OwnedStreamState, &state);
    const app = (try w.App.init(&.{.{ .method = .GET, .pattern = "/stream", .handler = ownedStreaming }}, &.{})).withServices(&registry);

    var head_input = std.Io.Reader.fixed("HEAD /stream HTTP/1.1\r\nHost: localhost\r\n\r\n");
    var head_output = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer head_output.deinit();
    try w.server.handleOne(app, std.testing.allocator, &head_input, &head_output.writer, .{});
    try std.testing.expectEqual(@as(usize, 0), state.writes);
    try std.testing.expectEqual(@as(usize, 1), state.releases);

    state = .{};
    var get_input = std.Io.Reader.fixed("GET /stream HTTP/1.1\r\nHost: localhost\r\n\r\n");
    var small_output_buffer: [32]u8 = undefined;
    var small_output = std.Io.Writer.fixed(&small_output_buffer);
    if (w.server.handleOne(app, std.testing.allocator, &get_input, &small_output, .{})) |_| {
        return error.ExpectedWriterFailure;
    } else |_| {}
    // The bounded writer may reject response headers before the body callback
    // is entered; ownership still must be released exactly once.
    try std.testing.expectEqual(@as(usize, 0), state.writes);
    try std.testing.expectEqual(@as(usize, 1), state.releases);
}

test "rejected response closes keep-alive and metrics reflect wire status" {
    const app = try wireApp();
    var metrics = w.Metrics{};
    var hooks = w.ObservabilityHooks{ .metrics = &metrics };
    var input = std.Io.Reader.fixed("GET /invalid HTTP/1.1\r\nHost: localhost\r\n\r\nGET / HTTP/1.1\r\nHost: localhost\r\n\r\n");
    var output = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer output.deinit();
    try w.server.handleConnectionWithIo(null, app, std.testing.allocator, &input, &output.writer, .{ .observability = &hooks });
    try std.testing.expect(std.mem.find(u8, output.written(), "500 Internal Server Error") != null);
    try std.testing.expect(std.mem.find(u8, output.written(), "connection: close") != null);
    try std.testing.expect(std.mem.find(u8, output.written(), "200 OK") == null);
    try std.testing.expectEqual(@as(u64, 1), metrics.snapshot().status_5xx);
    try std.testing.expectEqual(@as(u64, 0), metrics.snapshot().status_2xx);
    try expectWire("GET / HTTP/1.1\r\n\r\n", .{ .observability = &hooks }, &.{"400"}, null);
    try std.testing.expectEqual(@as(u64, 1), metrics.snapshot().status_4xx);
}

test "opaque bearer and session middleware enforce expiry, authorization and CSRF over HTTP" {
    const credentials = w.security.credentials;
    const fixture = struct {
        fn now() u64 {
            return 100;
        }
        fn authorize(_: w.Request, principal: []const u8) bool {
            return std.mem.eql(u8, principal, "alice");
        }
        fn identity(ctx: *w.Context) !w.Response {
            return w.Response.text(ctx.principal orelse "missing");
        }
        fn request(app: w.App, method: []const u8, headers: []const u8, status: []const u8, body: ?[]const u8) !void {
            const raw = try std.fmt.allocPrint(std.testing.allocator, "{s} /private HTTP/1.1\r\nHost: localhost\r\n{s}\r\n", .{ method, headers });
            defer std.testing.allocator.free(raw);
            var input = std.Io.Reader.fixed(raw);
            var output = std.Io.Writer.Allocating.init(std.testing.allocator);
            defer output.deinit();
            try w.server.handleOne(app, std.testing.allocator, &input, &output.writer, .{});
            try std.testing.expect(std.mem.find(u8, output.written(), status) != null);
            if (body) |expected| {
                try std.testing.expect(std.mem.endsWith(u8, output.written(), expected));
                try std.testing.expect(std.mem.find(u8, output.written(), "cache-control: no-store") != null);
            }
        }
    };
    var entries: [4]credentials.Entry = undefined;
    var store = try credentials.Store.init(&entries);
    const bearer = try store.issue(std.testing.io, .bearer, "alice", 90, 20);
    const expired = try store.issue(std.testing.io, .bearer, "alice", 80, 10);
    const denied = try store.issue(std.testing.io, .bearer, "bob", 90, 20);
    const browser = try store.issue(std.testing.io, .session, "alice", 90, 20);
    var policy = credentials.Policy{ .store = &store, .kind = .bearer, .now_ms = fixture.now, .authorize = fixture.authorize };
    var registry = w.services.Registry.init(std.testing.allocator);
    defer registry.deinit();
    try registry.provide(credentials.Policy, &policy);
    const routes = [_]w.Route{
        .{ .method = .GET, .pattern = "/private", .handler = fixture.identity, .middleware = &.{credentials.require} },
        .{ .method = .POST, .pattern = "/private", .handler = fixture.identity, .middleware = &.{credentials.require} },
    };
    const app = (try w.App.init(&routes, &.{})).withServices(&registry);
    var buffer: [512]u8 = undefined;
    try fixture.request(app, "GET", "", "401 Unauthorized", null);
    try fixture.request(app, "GET", try std.fmt.bufPrint(&buffer, "Authorization: Bearer {s}\r\n", .{bearer.token}), "200 OK", "alice");
    try fixture.request(app, "GET", try std.fmt.bufPrint(&buffer, "Authorization: Bearer {s}\r\nauthorization: Bearer {s}\r\n", .{ bearer.token, bearer.token }), "401 Unauthorized", null);
    try fixture.request(app, "GET", try std.fmt.bufPrint(&buffer, "Authorization: Bearer {s}\r\n", .{expired.token}), "401 Unauthorized", null);
    try fixture.request(app, "GET", try std.fmt.bufPrint(&buffer, "Authorization: Bearer {s}\r\n", .{denied.token}), "403 Forbidden", null);

    policy.kind = .session; // No concurrent requests during policy replacement in this fixture.
    try fixture.request(app, "GET", try std.fmt.bufPrint(&buffer, "Cookie: " ++ credentials.cookie_name ++ "={s}\r\n", .{browser.token}), "200 OK", "alice");
    try fixture.request(app, "POST", try std.fmt.bufPrint(&buffer, "Cookie: " ++ credentials.cookie_name ++ "={s}\r\n", .{browser.token}), "403 Forbidden", null);
    try fixture.request(app, "POST", try std.fmt.bufPrint(&buffer, "Cookie: " ++ credentials.cookie_name ++ "={s}\r\nX-CSRF-Token: {s}\r\n", .{ browser.token, browser.csrf.? }), "200 OK", "alice");
    try fixture.request(app, "POST", try std.fmt.bufPrint(&buffer, "Cookie: " ++ credentials.cookie_name ++ "={s}\r\nX-CSRF-Token: {s}\r\nX-CSRF-Token: {s}\r\n", .{ browser.token, browser.csrf.?, browser.csrf.? }), "403 Forbidden", null);
    try fixture.request(app, "GET", try std.fmt.bufPrint(&buffer, "Cookie: " ++ credentials.cookie_name ++ "={s}; " ++ credentials.cookie_name ++ "={s}\r\n", .{ browser.token, browser.token }), "401 Unauthorized", null);
    try std.testing.expect(store.revoke(browser.token));
    try fixture.request(app, "GET", try std.fmt.bufPrint(&buffer, "Cookie: " ++ credentials.cookie_name ++ "={s}\r\n", .{browser.token}), "401 Unauthorized", null);
}

test "asset manifest serves only registered paths with conditional GET and HEAD" {
    const serve = w.web.assets.handler(&.{
        .{ .path = "/assets/a.txt", .content_type = "text/plain", .bytes = "asset-body", .cache = .revalidate },
    });
    const app = try w.App.init(&.{.{ .method = .GET, .pattern = "/assets/*path", .handler = serve }}, &.{});
    const fixture = struct {
        fn wire(application: w.App, raw: []const u8) ![]u8 {
            var input = std.Io.Reader.fixed(raw);
            var output = std.Io.Writer.Allocating.init(std.testing.allocator);
            defer output.deinit();
            try w.server.handleOne(application, std.testing.allocator, &input, &output.writer, .{});
            return std.testing.allocator.dupe(u8, output.written());
        }
    };
    const first = try fixture.wire(app, "GET /assets/a.txt?cache=1 HTTP/1.1\r\nHost: localhost\r\n\r\n");
    defer std.testing.allocator.free(first);
    try std.testing.expect(std.mem.endsWith(u8, first, "asset-body"));
    const start = (std.mem.find(u8, first, "etag: ") orelse return error.MissingETag) + 6;
    const end = std.mem.findScalarPos(u8, first, start, '\r') orelse return error.MissingETag;
    const tag = first[start..end];
    var buffer: [512]u8 = undefined;
    const conditional = try fixture.wire(app, try std.fmt.bufPrint(&buffer, "GET /assets/a.txt HTTP/1.1\r\nHost: localhost\r\nIf-None-Match: \"other,tag\", W/{s}\r\n\r\n", .{tag}));
    defer std.testing.allocator.free(conditional);
    try std.testing.expect(std.mem.find(u8, conditional, "304 Not Modified") != null);
    try std.testing.expect(std.mem.endsWith(u8, conditional, "\r\n\r\n"));
    try std.testing.expect(std.mem.find(u8, conditional, "content-length:") == null);
    const head = try fixture.wire(app, "HEAD /assets/a.txt HTTP/1.1\r\nHost: localhost\r\n\r\n");
    defer std.testing.allocator.free(head);
    try std.testing.expect(std.mem.find(u8, head, "content-length: 10") != null);
    try std.testing.expect(std.mem.endsWith(u8, head, "\r\n\r\n"));
    for ([_][]const u8{ "/assets/../a.txt", "/assets/%2e%2e/a.txt", "/assets/a%2Ftxt", "/assets/missing" }) |path| {
        const response = try fixture.wire(app, try std.fmt.bufPrint(&buffer, "GET {s} HTTP/1.1\r\nHost: localhost\r\n\r\n", .{path}));
        defer std.testing.allocator.free(response);
        try std.testing.expect(std.mem.find(u8, response, "404 Not Found") != null);
    }
}

test "embedded gzip negotiates representation, validators and HEAD over HTTP" {
    const compressed = [_]u8{ 31, 139, 8, 0, 0, 0, 0, 0, 0, 10, 75, 44, 46, 78, 45, 209, 77, 202, 79, 169, 4, 0, 213, 125, 222, 188, 10, 0, 0, 0 };
    const handler = w.web.assets.handler(&.{.{
        .path = "/a.txt",
        .content_type = "text/plain",
        .bytes = "asset-body",
        .gzip = &compressed,
        .cache = .revalidate,
    }});
    const app = try w.App.init(&.{.{ .method = .GET, .pattern = "/a.txt", .handler = handler }}, &.{});
    const client = w.TestClient.init(std.testing.allocator, app);
    const accept: w.Header = .{ .name = "accept-encoding", .value = "gzip" };
    var plain = try client.get("/a.txt", &.{});
    defer plain.deinit();
    try std.testing.expectEqualStrings("asset-body", plain.body);
    try std.testing.expectEqualStrings("Accept-Encoding", plain.header("vary").?);
    var gzip = try client.get("/a.txt", &.{accept});
    defer gzip.deinit();
    try std.testing.expectEqualSlices(u8, &compressed, gzip.body);
    try std.testing.expectEqualStrings("gzip", gzip.header("content-encoding").?);
    try std.testing.expect(!std.mem.eql(u8, plain.header("etag").?, gzip.header("etag").?));

    var conditional = try client.get("/a.txt", &.{ accept, .{ .name = "if-none-match", .value = gzip.header("etag").? } });
    defer conditional.deinit();
    try std.testing.expectEqual(w.Status.not_modified, conditional.status);
    try std.testing.expectEqualStrings("Accept-Encoding", conditional.header("vary").?);
    try std.testing.expectEqualStrings("", conditional.body);
    var fallback = try client.get("/a.txt", &.{.{ .name = "accept-encoding", .value = "gzip;q=0.2" }});
    defer fallback.deinit();
    try std.testing.expectEqualStrings("asset-body", fallback.body);
    var head = try client.head("/a.txt", &.{accept});
    defer head.deinit();
    try std.testing.expectEqualStrings("30", head.header("content-length").?);
    try std.testing.expectEqualStrings("", head.body);
    var rejected = try client.get("/a.txt", &.{.{ .name = "accept-encoding", .value = "gzip;q=0, *;q=0" }});
    defer rejected.deinit();
    try std.testing.expectEqual(w.Status.not_acceptable, rejected.status);
}

test "multipart browser form reaches a native route and malformed input is rejected" {
    const upload = struct {
        fn handle(ctx: *w.Context) !w.Response {
            var slots: [2]w.http.multipart.Part = undefined;
            const parts = w.http.multipart.parse(ctx.request, &slots, .{ .max_part_bytes = 32 }) catch
                return w.Response.text("Invalid multipart form").withStatus(.bad_request);
            if (parts.len != 2 or !std.mem.eql(u8, parts[0].name, "title") or parts[1].filename == null)
                return w.Response.text("Missing fields").withStatus(.bad_request);
            return w.Response.json(ctx.allocator, .{ .title = parts[0].data, .bytes = parts[1].data.len });
        }
    }.handle;
    const app = try w.App.init(&.{.{ .method = .POST, .pattern = "/upload", .handler = upload }}, &.{});
    const body = "--demo\r\nContent-Disposition: form-data; name=\"title\"\r\n\r\nphoto\r\n--demo\r\nContent-Disposition: form-data; name=\"image\"; filename=\"pic.png\"\r\nContent-Type: image/png\r\n\r\n\x00\xffABC\r\n--demo--\r\n";
    var buffer: [1024]u8 = undefined;
    for ([_][]const u8{ body, body[0 .. body.len - 10] }, 0..) |payload, index| {
        const raw = try std.fmt.bufPrint(&buffer, "POST /upload HTTP/1.1\r\nHost: localhost\r\nContent-Type: multipart/form-data; boundary=demo\r\nContent-Length: {d}\r\n\r\n{s}", .{ payload.len, payload });
        var input = std.Io.Reader.fixed(raw);
        var output = std.Io.Writer.Allocating.init(std.testing.allocator);
        defer output.deinit();
        try w.server.handleOne(app, std.testing.allocator, &input, &output.writer, .{});
        if (index == 0) {
            try std.testing.expect(std.mem.find(u8, output.written(), "200 OK") != null);
            try std.testing.expect(std.mem.endsWith(u8, output.written(), "{\"title\":\"photo\",\"bytes\":5}"));
        } else try std.testing.expect(std.mem.find(u8, output.written(), "400 Bad Request") != null);
    }
}

test "borrowed file download streams fixed length, single range, HEAD and 416" {
    const io = std.testing.io;
    var directory = std.testing.tmpDir(.{});
    defer directory.cleanup();
    const payload = try std.testing.allocator.alloc(u8, 40000);
    defer std.testing.allocator.free(payload);
    for (payload, 0..) |*b, i| b.* = @intCast(i % 251);
    try directory.dir.writeFile(io, .{ .sub_path = "download.bin", .data = payload });
    const file = try directory.dir.openFile(io, "download.bin", .{});
    defer file.close(io);
    var download = w.web.files.Download{ .file = file, .io = io, .max_bytes = 50000 };
    var registry = w.services.Registry.init(std.testing.allocator);
    defer registry.deinit();
    try registry.provide(w.web.files.Download, &download);
    const fixture = struct {
        fn handler(ctx: *w.Context) !w.Response {
            return ctx.service(w.web.files.Download).?.respond(ctx.allocator, ctx.request);
        }
        fn request(app: w.App, raw: []const u8, wanted_status: []const u8, wanted_header: []const u8, expected: ?[]const u8) !void {
            var input = std.Io.Reader.fixed(raw);
            var output = std.Io.Writer.Allocating.init(std.testing.allocator);
            defer output.deinit();
            try w.server.handleOne(app, std.testing.allocator, &input, &output.writer, .{});
            const separator = std.mem.find(u8, output.written(), "\r\n\r\n") orelse return error.MissingHeader;
            try std.testing.expect(std.mem.find(u8, output.written()[0..separator], wanted_status) != null);
            try std.testing.expect(std.mem.find(u8, output.written()[0..separator], wanted_header) != null);
            if (expected) |bytes| try std.testing.expectEqualSlices(u8, bytes, output.written()[separator + 4 ..]);
        }
    };
    const app = (try w.App.init(&.{.{ .method = .GET, .pattern = "/download", .handler = fixture.handler }}, &.{})).withServices(&registry);
    try fixture.request(app, "GET /download HTTP/1.1\r\nHost: localhost\r\n\r\n", "200 OK", "content-length: 40000", payload);
    try fixture.request(app, "HEAD /download HTTP/1.1\r\nHost: localhost\r\n\r\n", "200 OK", "content-length: 40000", "");
    try fixture.request(app, "GET /download HTTP/1.1\r\nHost: localhost\r\nRange: bytes=16000-32000\r\n\r\n", "206 Partial Content", "content-range: bytes 16000-32000/40000", payload[16000..32001]);
    try fixture.request(app, "GET /download HTTP/1.1\r\nHost: localhost\r\nRange: bytes=-9\r\n\r\n", "206 Partial Content", "content-range: bytes 39991-39999/40000", payload[39991..]);
    try fixture.request(app, "GET /download HTTP/1.1\r\nHost: localhost\r\nRange: bytes=40000-\r\n\r\n", "416 Range Not Satisfiable", "content-range: bytes */40000", null);
    // Repeated reads use positional offsets, not a shared file cursor.
    try fixture.request(app, "GET /download HTTP/1.1\r\nHost: localhost\r\nRange: bytes=0-1\r\n\r\n", "206 Partial Content", "content-range: bytes 0-1/40000", payload[0..2]);
}
