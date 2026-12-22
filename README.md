# KokoW

**Define once. Run native.**

KokoW is a native, contract-first web framework written in Zig. It aims to make
HTTP application development predictable, fast and composable by combining
small runtime primitives with build-time contracts from [Koko IDL](https://github.com/ivanUri/koko-idl).

This is the initial development foundation (0.1.0-dev), not a production server.
The default build has no third-party runtime dependencies.

See [docs/QUICKSTART.md](docs/QUICKSTART.md) for the high-level application
facade and [docs/CLI.md](docs/CLI.md) for `kokow new`, `dev`, `build`, `test`
and `generate`.

## Quick start

Install Zig **0.17.1**, the toolchain used by the Koko ecosystem.

```sh
zig build
zig build test
zig build run -- 8080
```

In another terminal:

```sh
curl http://127.0.0.1:8080/health
curl http://127.0.0.1:8080/hello/Zig
curl -X POST http://127.0.0.1:8080/echo -H 'Content-Type: application/json' -d '{"message":"hello"}'
```

The example listens on loopback only. Do not expose it directly to the public
Internet: TLS, distributed rate limiting and a concrete application identity
provider are still outside the verified framework scope.

Writing handlers: [guide](docs/GUIDE.md). Something fails:
[troubleshooting](docs/TROUBLESHOOTING.md). See also
[contributing](CONTRIBUTING.md), [changelog](CHANGELOG.md) and the
[MIT license](LICENSE).

## Start a project

Follow the [Quickstart](docs/QUICKSTART.md) to create a minimal, API or
fullstack starter with a clear folder layout and a runnable health route.

For a larger example, [Koko API](examples/koko-api) shows PostgreSQL CRUD with
native bindings and a generated TypeScript client. It defaults to loopback and
also has an [optional Swagger UI explorer](examples/koko-api/README.md#optional-swagger-ui)
served from the generated OpenAPI contract.

KokoWatch keeps backend and frontend separate: the native Zig/KokoW backend is
in [`koko-app`](koko-app), while the independent Next.js dashboard is in
[`frontend`](frontend). Start the backend first, run `zig build generate` in
`koko-app`, then follow [`frontend/README.md`](frontend/README.md). The Next.js
proxy keeps the backend bearer token server-side.

## Application API

```zig
const std = @import("std");
const w = @import("kokow");

fn hello(ctx: *w.Context) !w.Response {
    return w.Response.json(ctx.allocator, .{ .hello = ctx.param("name").? });
}

const routes = [_]w.Route{
    .{ .method = .GET, .pattern = "/hello/:name", .handler = hello,
       .operation_id = "hello" },
};

pub fn main(init: std.process.Init) !void {
    const app = try w.App.init(&routes, &.{});
    const address = try std.Io.net.IpAddress.parse("127.0.0.1", 8080);
    try w.server.serve(init.io, init.gpa, address, app, .{});
}
```

KokoW exports a Zig package module named `kokow`; applications can add it to
their build graph without starting a server.

For application startup configuration, `kokow.env.Environment` loads process
variables plus an optional local `.env` file without overwriting deployment
variables. See [the environment configuration guide](docs/ENVIRONMENT.md).

For applications that need composition, `ApplicationBuilder` adds module
registration, typed non-owning services, lifecycle hooks and compile-time route
groups while keeping the direct `App.init` API available for small programs.
See [the architecture overview](docs/architecture/OVERVIEW.md) and create a
minimal app with `kokow new my-app --template minimal`.

## Koko IDL contract example

```sh
zig build -Dwith-idl=true idl-check
```

The opt-in gate uses an immutable pinned compiler revision, validates
`examples/koko-api/contracts/echo.idl`, generates Zig declarations, compiles a native
implementation against the generated function signature, and tests the generated
input/output types through real HTTP message dispatch. The framework's default
runtime does not depend on the compiler.

HTTP mapping is deliberately separate from WebIDL. Version-1 mapping metadata
in `examples/koko-api/contracts/echo.http.json` specifies the route, status and JSON
projection; `idl-check` generates typed native route adapters around the
generated Koko IDL service signatures. The same mapping generates deterministic
OpenAPI and TypeScript client artifacts under `packages/client-ts`; frontend
framework integration remains optional.

The optional Koko WebSocket adapter is verified with:

```sh
zig build -Dwith-websocket=true websocket-check
```

It handles bounded protocol state after the native HTTP upgrade. TLS remains
a reverse-proxy concern; application identity policy is caller-owned.

Production completion is tracked in
[`docs/PRODUCTION_CHECKLIST.md`](docs/PRODUCTION_CHECKLIST.md). It separates
verified framework foundations from TLS, identity, storage, observability and
deployment gates that still require implementation.

## Scope today

| Implemented foundation | Explicitly deferred |
|---|---|
| Transport-independent dispatch, concurrent serving, keep-alive and deadlines | TLS, distributed rate limiting and observability exporters/alerting |
| Static/parameterized/wildcard routes, safe path normalization, bounded query parsing, compiled route ordering, named reverse generation, precedence and method matching | Dynamic route registry and richer query decoding |
| Middleware, fail-closed auth, opaque sessions, CSRF and bounded rate-limit gates | External identity providers and distributed sessions/rate limits |
| Typed JSON inputs and outputs, generated HTTP bindings and OpenAPI/TypeScript client | Frontend framework integration |
| Vendor-neutral database pool, PostgreSQL libpq adapter, typed values/results, transactions, migrations, lifecycle DI and curl API example | Additional database drivers and application-specific recovery policy |
| Bounded HTTP/1 head/body, chunked body, streaming response and optional WebSocket upgrade and adapter | HTTP/2, native TLS |
| HEAD fallback, 404/405, embedded assets, bounded multipart and ranged file streaming | Streaming multipart parser |
| Loopback demo, wire tests, request/trace instrumentation, health probes, CI and benchmark baseline | Production hardening and enforced performance SLA |

The transport uses Zig's standard HTTP/1 implementation rather than introducing
a novel wire parser. Path parameters decode only RFC3986 unreserved bytes;
reserved delimiters such as `%2F` remain encoded, and query parsing is bounded
without imposing product-specific percent-decoding. Request and response
lifetimes are bounded by the dispatch arena; see
[Architecture](docs/ARCHITECTURE.md) and [Roadmap](docs/ROADMAP.md).

Database support is adapter-based: the framework provides pool, transaction,
migration and lifecycle contracts, while a vendor driver owns wire protocol,
authentication and SQL/dialect semantics. See [Database](docs/DATABASE.md).

## Verification

```sh
zig build fmt
zig build test
zig build test -Doptimize=ReleaseSafe
zig build
node scripts/smoke.ts
node scripts/progress.ts
zig build -Dwith-idl=true idl-check
```

See the [progress ledger](docs/PROGRESS.md) for what has actually been tested.
No performance or production-readiness claims are made.

### Optional opaque credentials

`security.credentials` provides fixed-capacity bearer/API-key and browser
session authentication, explicit expiry/revocation and CSRF enforcement.
See [credential integration](docs/SECURITY.md) for the native API and
deployment limits. No mandatory identity provider or Node dependency.

### Native assets and form uploads

Use `web.assets.handler` for explicit embedded asset manifests with GET/HEAD,
ETags and conditional responses. `http.multipart.parse` provides bounded
browser-style multipart form parsing without allocating or writing upload
files. See [web integration](docs/WEB.md) for examples and boundaries.

### Native production lifecycle and transport

Opt into `Application.runWithSignals` for supervisor-driven drain, and set
finite shutdown/read/write budgets. Explicit `Response.websocket` upgrades
run application middleware and origin/subprotocol checks before transferring
the stream to the pinned Koko WebSocket adapter. `web.files.Download`
streams an application-owned regular file with HEAD and single byte ranges.
See [deployment](docs/DEPLOYMENT.md) and [web integration](docs/WEB.md).
