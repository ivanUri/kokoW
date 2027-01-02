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
| `kokow g database` | adds a PostgreSQL pool and migrations |
| `kokow migrate [down <version>]` | applies or undoes migrations |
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

## Typed input, errors and OpenAPI

A request type carries its own rules. The same type drives validation and the
API document:

```zig
const CreateUser = struct {
    name: []const u8,
    email: []const u8,

    pub const rules = .{
        .name = .{ .min_len = 1, .max_len = 64 },
        .email = .{ .format = .email },
    };
};

fn create(ctx: *w.Context) !w.Response {
    const user = try ctx.body(CreateUser); // 400 names the field and the rule
    return (try ctx.json(user)).withStatus(.created);
}

try app.describe(.POST, "/users", create, .{ .body = CreateUser, .status = .created });
try app.serveOpenApi(.{ .title = "Shop", .version = "1.0.0" }); // /openapi.json
```

A misspelled rule or field does not compile. Returning `error.NotFound`,
`error.Unauthorized` and similar gives that status as JSON; `app.onError`
replaces the format.

## Included

| Need | Use |
| --- | --- |
| API explorer in the browser | `w.serveDocs(&app, "/docs")` |
| Request log | `app.use(w.logger.middleware)` |
| Repeating jobs | `w.Scheduler` |
| Query string as a struct | `ctx.queryInto` |
| Typed configuration | `environment.parseInto` |
| Route and query values | `ctx.paramAs`, `ctx.queryAs` |
| Server-side sessions and bearer tokens, with CSRF | `w.security.credentials` |
| Signed tokens (HS256) | `w.jwt.sign`, `w.jwt.verify` |
| Cookies | `w.Cookie`, `response.withCookie` |
| Server-Sent Events | `w.sse.send` with `ctx.stream` |
| Response gzip | `app.use(w.compression.middleware)` |
| Client address | `ctx.clientIp` |

`ctx.queryInto` and `parseInto` fill a struct the same way:

```zig
const Page = struct { page: u32 = 1, limit: u8 = 20, q: ?[]const u8 };
const Settings = struct { database_url: []const u8, port: u16 = 8080 };

const page = try ctx.queryInto(Page); // ?page=2&q=ada
var environment = try w.env.Environment.loadDefault(allocator, init.io, init.minimal.environ);
const settings = try environment.parseInto(Settings); // DATABASE_URL, PORT
```

A job starts after startup and stops with the application:

```zig
var jobs: w.Scheduler = .{}; // must outlive the runtime
try jobs.every("cleanup", 60_000, &sessions, Sessions.removeExpired);
try jobs.install(&app);
```

## PostgreSQL

`kokow g database` adds a module that opens a pool and applies migrations at
startup. It is the only part that needs a C library (libpq), and it is built
only when asked for. Set `DATABASE_URL`; for the build, install `libpq-dev` on
Linux or set `POSTGRES_PREFIX` to the PostgreSQL directory on Windows and
macOS. On Windows its `bin` must also be on `PATH`.

Pending migrations run in one transaction under a lock, so instances starting
together are safe. A migration may hold several statements, but none that
PostgreSQL refuses inside a transaction, such as `CREATE INDEX CONCURRENTLY`.
The generated module reads `DATABASE_URL` from the process environment, not from
`.env`. `kokow migrate down <version>` needs `down_sql` on every migration it undoes.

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
zig build bench                # loopback throughput and latency
zig build -Dwith-postgres=true -Dpostgres-prefix=<dir> \
  -Dpostgres-test-conninfo="host=127.0.0.1 user=postgres dbname=test" postgres-check
zig build -Dwith-websocket=true websocket-check
```

See [CONTRIBUTING.md](CONTRIBUTING.md).

## Before exposing a server to the internet

- The generated project serves `/docs` and `/openapi.json` without
  authentication. Remove them where the API should not be public.
- TLS is not included. Put a reverse proxy in front.
- Review `server.Options`: body size, timeouts, worker and connection limits.
- Add authentication and rate limiting for anything that is not public. Behind
  a proxy, `ctx.clientIp` is the proxy's address, so rate limit there.
- Many slow clients can delay other requests, and the write timeout bounds each
  write rather than a whole response. A buffering proxy covers both.

See the [changelog](CHANGELOG.md) and the [MIT license](LICENSE).
