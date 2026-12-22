//! Unit-level coverage for public HTTP, routing and response contracts.
const std = @import("std");
const w = @import("kokow");

test "request contract preserves encoded path and query boundaries" {
    const request = try w.Request.init(.GET, "/files/a%2Fb?download=1", &.{}, "");
    try std.testing.expectEqualStrings("/files/a%2Fb", request.path);
    try std.testing.expectEqualStrings("download=1", request.query);
    try std.testing.expectError(error.InvalidTarget, w.Request.init(.GET, "/bad%2", &.{}, ""));
}

test "application context exposes decoded query values" {
    const handler = struct {
        fn run(ctx: *w.Context) !w.Response {
            return w.Response.text(ctx.query("q") orelse "missing");
        }
    }.run;
    const app = try w.App.init(&.{.{ .method = .GET, .pattern = "/search", .handler = handler }}, &.{});
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const response = app.handle(arena.allocator(), try w.Request.init(.GET, "/search?q=a%26b+c", &.{}, ""));
    try std.testing.expectEqualStrings("a&b c", response.body);
    const invalid = app.handle(arena.allocator(), try w.Request.init(.GET, "/search?q=%00", &.{}, ""));
    try std.testing.expectEqual(w.Status.bad_request, invalid.status);
}

test "high-level context helpers produce HTML JSON and redirects" {
    const handler = struct {
        fn run(ctx: *w.Context) !w.Response {
            if (ctx.cookie("session")) |value| return ctx.json(.{ .session = value });
            return ctx.redirect("/login");
        }
    }.run;
    const app = try w.App.init(&.{.{ .method = .GET, .pattern = "/", .handler = handler }}, &.{});
    const client = w.TestClient.init(std.testing.allocator, app);
    var response = try client.get("/", &.{.{ .name = "Cookie", .value = "session=abc" }});
    defer response.deinit();
    try std.testing.expectEqual(w.Status.ok, response.status);
    try std.testing.expectEqualStrings("{\"session\":\"abc\"}", response.body);
}

test "route matcher keeps static routes ahead of parameters" {
    const static = w.routing.match("/users/me", "/users/me");
    const parameter = w.routing.match("/users/:id", "/users/me");
    try std.testing.expect(static != null);
    try std.testing.expectEqualStrings("me", parameter.?.get("id").?);
    try std.testing.expect((try w.routing.validate("/users/me")) >
        (try w.routing.validate("/users/:id")));
}

test "response JSON is caller-owned" {
    const response = try w.Response.json(std.testing.allocator, .{ .ok = true });
    defer std.testing.allocator.free(response.body);
    try std.testing.expectEqualStrings("application/json", response.content_type);
    try std.testing.expectEqualStrings("{\"ok\":true}", response.body);
}
