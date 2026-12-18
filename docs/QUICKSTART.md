# KokoW Quick Start

Install Zig 0.17.1, build the native CLI, then create an application:

```sh
zig build -Doptimize=ReleaseFast
zig-out/bin/kokow new my-app --template api
cd my-app
../kokoW/zig-out/bin/kokow dev
```

The generated app uses the high-level facade and binds to `127.0.0.1:8080` by
default. The low-level API remains available when an application needs direct
control over `ApplicationBuilder`, `Runtime`, transport options or allocators.

## First route

```zig
var app = try w.Application.init(init.gpa);
defer app.deinit();
try app.get("/health", health);
try app.run(init);
```

Use `initWithOptions` to change the loopback port or pass bounded runtime
limits. `build()` exposes the canonical `Runtime` when the application needs
manual start, shutdown, database migration or server integration.

## Contract-first flow

Keep data types and operation signatures in Koko-IDL. Put HTTP-only method,
path, query and status metadata in the mapping document, then run:

```sh
node tools/codegen/http-mapping.ts --input contracts/api.http.json --output generated/api.zig
node tools/codegen/openapi-client.ts --input contracts/api.http.json --openapi frontend/openapi.json --client frontend/generated/api.ts
```

The IDL compiler is a lazy build-time dependency. It is not imported by the
native production module.
