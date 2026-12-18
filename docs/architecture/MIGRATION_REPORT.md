# KokoW architecture migration report

Reference baseline: commit `8840411`.

This batch is architecture-only. No new concurrency, authentication,
WebSocket, database or P1/P2 feature was introduced. Existing runtime behavior
was moved behind canonical subsystem boundaries and kept through the public
root facade.

## Before

| Legacy implementation | Target boundary | Problem |
|---|---|---|
| `src/app.zig` | `src/core`, `src/routing`, `src/middleware` | application, routing and middleware were one implementation |
| `src/http.zig` | `src/http/request.zig`, `response.zig`, `headers.zig` | HTTP values were monolithic |
| `src/router.zig` | `src/routing/router.zig`, `matcher.zig`, `params.zig` | routing was at the source root |
| `src/server.zig` | `src/runtime/server.zig`, `connection.zig`, `src/http/http1/` | listener, connection and HTTP/1 framing were combined |
| `src/core/services.zig` | `src/services/registry.zig` | service ownership lived under core by accident |
| Koko IDL build hook | `src/contract`, `tools/codegen` | no explicit KokoW contract adapter boundary |

## After

- The legacy implementation files were removed, not retained as parallel
  copies.
- HTTP primitives are canonical under `src/http/`; HTTP/1 framing is under
  `src/http/http1/`.
- Application dispatch is under `src/core/application.zig`; route grammar and
  route metadata are under `src/routing/`; middleware context and continuation
  are under `src/middleware/`.
- Runtime listener/connection ownership is under `src/runtime/server.zig` and
  `src/runtime/connection.zig`.
- Services are canonical under `src/services/registry.zig`.
- `src/root.zig` preserves the existing public API and adapts `App` to the
  runtime `Dispatcher` interface without making runtime import application.
- Contract, security, web, observability, integrations and testing subsystems
  now have real entry points, contracts, ownership comments and tests.
- Taskboard and minimal continue to consume `@import("kokow")`; no business
  logic was moved into framework runtime modules.

## Dependency and lifecycle rules

The architecture gate checks required paths, forbidden legacy files, relative
imports and cycles. Runtime owns accepted streams and connection cleanup;
application owns route/service tables; HTTP values borrow request/response
bytes for one dispatch; middleware borrows context; optional integrations are
leaves. Cancellation/deadline are shared runtime contracts, while middleware
is explicitly forbidden from importing socket/listener implementation.

## Verification

| Command | Result |
|---|---|
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |
| `zig build test --summary all` | PASS: 48 root tests + 3 integration tests |
| `zig build fmt` | PASS |
| `zig build -Doptimize=ReleaseSafe test --summary all` | PASS |
| `zig build` in `examples/minimal` | PASS |
| Taskboard native tests/build/smoke | PASS |
| `zig build -Dwith-idl=true idl-check` | PASS |
| Windows cross-build | PASS; hosted native Windows remains CI evidence |

## Remaining gaps

The architecture is locked, but optional implementation remains intentionally
deferred: generated HTTP mappings/OpenAPI/TypeScript SDK, concrete security
providers/TLS, external integrations, fuzz targets, benchmarks and a full
standalone conformance taxonomy. These are not permission to extend legacy
paths; each future change requires an ADR and must use the canonical module.
