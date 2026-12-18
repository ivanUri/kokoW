# KokoW Quick Start

Install Zig 0.17.1, build the native CLI, then create an application:

```sh
zig build -Doptimize=ReleaseFast
zig-out/bin/kokow new my-app --template api --framework-path .
cd my-app
../kokoW/zig-out/bin/kokow dev
```

The generated app uses the high-level facade and binds to `127.0.0.1:8080` by
default. The low-level API remains available when an application needs direct
control over `ApplicationBuilder`, `Runtime`, transport options or allocators.

Generate the starter contract artifacts with:

```sh
../kokoW/zig-out/bin/kokow generate
```

This writes `generated/health.contract.zig`, `generated/health.generated.zig`,
`generated/health.openapi.json` and `generated/health.ts`. API and fullstack
builds consume the generated Zig contract; the fullstack frontend imports
the generated SDK. The default remote dependency also supports generation.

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

Path and query values are declared in the HTTP mapping and are passed into the
native request value through `native_input_fields`; they are also represented
as OpenAPI parameters and typed client arguments.

The IDL compiler is a lazy build-time dependency. It is not imported by the
native production module.
