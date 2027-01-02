# KokoW

A native web framework written in Zig. The default build has no third-party
runtime dependencies.

This is a development release (0.1.0-dev). The public API may change before
1.0, and it has not been proven under production traffic.

## Requirements

Zig 0.17.1.

## Install

```sh
zig fetch --save git+https://github.com/ivanUri/kokoW
```

In `build.zig`, add the module to your executable:

```zig
const kokow = b.dependency("kokow", .{ .target = target, .optimize = optimize });
exe.root_module.addImport("kokow", kokow.module("kokow"));
```

## Example

This is [examples/hello.zig](examples/hello.zig):

```zig
const std = @import("std");
const w = @import("kokow");

fn hello(ctx: *w.Context) !w.Response {
    return w.Response.json(ctx.allocator, .{ .hello = ctx.param("name").? });
}

const routes = [_]w.Route{
    .{ .method = .GET, .pattern = "/hello/:name", .handler = hello, .operation_id = "hello" },
};

pub fn main(init: std.process.Init) !void {
    const app = try w.App.init(&routes, &.{});
    const address = try std.Io.net.IpAddress.parse("127.0.0.1", 8080);
    try w.server.serve(init.io, init.gpa, address, app, .{});
}
```

Run it and open <http://127.0.0.1:8080/hello/world>:

```sh
zig build hello
```

## Development

```sh
zig build test
zig build test -Doptimize=ReleaseSafe
zig build fmt
zig build examples
zig build -Dwith-websocket=true websocket-check
```

See [CONTRIBUTING.md](CONTRIBUTING.md).

## Before exposing a server to the internet

- TLS is not included. Put a reverse proxy in front.
- Review `server.Options`: body size, timeouts, worker and connection limits.
- Add authentication and rate limiting for anything that is not public. A
  request does not expose the peer address, so rate limit by client IP in the
  proxy.
- Many slow clients can delay other requests, and the write timeout bounds each
  write rather than a whole response. A buffering proxy covers both.

See the [changelog](CHANGELOG.md) and the [MIT license](LICENSE).
