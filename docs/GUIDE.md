# Writing handlers

This guide assumes a project created with `kokow new`; see the
[Quickstart](QUICKSTART.md).

## A handler

A handler receives a request context and returns a response.

```zig
const w = @import("kokow");

pub fn show(ctx: *w.Context) !w.Response {
    const id = ctx.param("id").?; // from the route "/users/:id"
    const verbose = ctx.query("verbose") != null;
    return ctx.json(.{ .id = id, .verbose = verbose });
}
```

Register it where the app is composed (`src/app.zig`):

```zig
try app.get("/users/:id", users.show);
```

`ctx.allocator` lives for one request, so response data allocated from it needs
no explicit free. Do not keep request data after the handler returns.

## JSON input

```zig
pub fn create(ctx: *w.Context) !w.Response {
    const input = ctx.parseJson(struct { name: []const u8 }) catch
        return ctx.text("invalid JSON").withStatus(.bad_request);
    defer input.deinit();
    return (try ctx.json(.{ .name = input.value.name })).withStatus(.created);
}
```

## Errors

An error returned by a handler becomes `500 Internal Server Error`. The client
gets no detail; the server log names the error, method and path. Return an
explicit status for failures the client can fix.

## Middleware

```zig
fn requireToken(ctx: *w.Context, next: w.Next) !w.Response {
    if (ctx.header("authorization") == null)
        return ctx.text("unauthorized").withStatus(.unauthorized);
    return next.run(ctx);
}
```

Apply it to every route with `try app.use(requireToken);`, or to a group:

```zig
const admin = app.group("/admin", &.{requireToken});
try admin.get("/stats", stats);
```

This example only checks that the header exists. For real authentication see
[Security](SECURITY.md).

## Testing

`w.TestClient` runs the HTTP adapter in memory, without a port.

```zig
test "show returns the id" {
    const app = try w.App.init(&.{.{ .method = .GET, .pattern = "/users/:id", .handler = show }}, &.{});
    const client = w.TestClient.init(std.testing.allocator, app);
    var response = try client.get("/users/7", &.{});
    defer response.deinit();
    try std.testing.expectEqual(w.Status.ok, response.status);
}
```

## Limits to know

| Setting | Default | Meaning |
|---|---|---|
| Request read timeout | 10 s | Whole request, head and body, must arrive in this time |
| Write timeout | 10 s | Per write to the client |
| Handler slots (`max_workers`) | 4 | Handlers running at the same time |
| Connection threads | 128 | Connections served at the same time |
| Queue capacity | 64 | Accepted connections waiting for a thread; beyond this they are reset |
| Body size | 1 MiB | Larger requests get 413 |

A keep-alive connection occupies its thread while idle. Put a reverse proxy in
front when you expect more clients than these limits.
