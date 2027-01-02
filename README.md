# KokoW

A native web framework written in Zig. The default build has no third-party
runtime dependencies.

This is a development release (0.1.0-dev). The public API may change before
1.0, and it has not been proven under production traffic.

## Quick start

Requires [Zig 0.17.1](https://ziglang.org/download/) and Git.

Install the `kokow` command.

Windows (PowerShell):

```powershell
irm https://raw.githubusercontent.com/ivanUri/kokoW/main/install.ps1 | iex
```

Linux and macOS:

```sh
curl -fsSL https://raw.githubusercontent.com/ivanUri/kokoW/main/install.sh | sh
```

Create an application and run it:

```sh
kokow new shop
cd shop
kokow dev
```

Open <http://127.0.0.1:8080/users>. `kokow dev` rebuilds when you save a file.

## Commands

| Command | Does |
| --- | --- |
| `kokow new <name>` | creates an application |
| `kokow g res <name>` | adds a module with controller, service and test |
| `kokow g middleware <name>` | adds a middleware |
| `kokow dev` | runs and rebuilds on change |
| `kokow run`, `build`, `test` | the matching `zig build` step |
| `kokow doctor` | checks the toolchain and the default port |

## Application structure

Each feature is a module, much like in NestJS. There are no decorators or
reflection: wiring is ordinary Zig that is checked at compile time.

```
src/
  main.zig                 starts the process
  app.zig                  the list of modules
  modules/users/
    module.zig             creates the service, registers the controller, tests
    controller.zig         routes, input checks, responses
    service.zig            business logic, no HTTP
```

A controller declares its routes and reads its service from the context:

```zig
pub fn register(app: *w.Application) !void {
    const routes = app.group("/users", &.{});
    try routes.get("", list);
    try routes.get("/:id", find);
    try routes.post("", create);
}

fn list(ctx: *w.Context) !w.Response {
    const service = ctx.service(UsersService).?;
    return ctx.json(try service.list(ctx.allocator));
}
```

## Use the library without the CLI

```sh
zig fetch --save git+https://github.com/ivanUri/kokoW
```

```zig
const kokow = b.dependency("kokow", .{ .target = target, .optimize = optimize });
exe.root_module.addImport("kokow", kokow.module("kokow"));
```

The smallest server is [examples/hello.zig](examples/hello.zig); run it with
`zig build hello`.

## Development

```sh
zig build test
zig build test -Doptimize=ReleaseSafe
zig build fmt
zig build examples
zig build cli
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
