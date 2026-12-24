# KokoW architecture migration report

Reference baseline: commit `8840411`.

This batch is architecture-only. No new concurrency, authentication, database
or P1/P2 feature was introduced. Existing runtime behavior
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
deferred: concrete security providers/TLS, external integrations, frontend
framework integration and native WebSocket upgrade I/O. These are not
permission to extend legacy paths; each future change requires an ADR and must
use the canonical module.

## Performance Lab boundary - 2026-12-22

`benchmarks/performance` now owns the official repeatable measurement contract.
The native KokoW adapter is separate from runtime code; Node tooling records
environment/configuration, supervises the process tree, validates complete
status/body/media-type/header contracts, measures startup-to-first-valid-
response, samples RSS/CPU in an isolated monitor worker and compares only full
environment/configuration-symmetric runs using medians, MAD, CV, error rates
and explicit RSS thresholds. Adapter packs now pin upstream commits, dependency
locks, route contracts and evidence states; the runner preserves
`IMPLEMENTED_PENDING_VERIFICATION`, `BLOCKED` and `NOT_SUPPORTED` without
fabricating metrics. The current adapter execution contract is generic across
KokoW and third-party packs; contract v4 adds request-derived variants, echo
checksums and observable streaming requirements. See ADR-0060, ADR-0061,
ADR-0062, ADR-0063 and ADR-0064.

## Vendor-neutral database engine batch - 2026-12-19

The integrations boundary now contains `src/integrations/database.zig`, a
dependency-free database engine contract for bounded pool admission, typed
query/result ownership, transactions, ordered migrations and Runtime lifecycle
installation. The default build still contains no concrete database client;
PostgreSQL, MySQL, SQLite, Mongo-like and KokoB drivers remain optional leaves.
This preserves the migration rule that integrations do not become core
dependencies while making the storage boundary executable and testable.

## Versioned HTTP mapping batch — 2026-12-18

The contract boundary now owns version-1 HTTP mapping validation in
`src/contract/http.zig`. Mapping documents remain separate from WebIDL and are
generated through `tools/codegen/http-mapping.ts` using the versioned template
under `tools/templates`. The opt-in IDL build validates the source IDL, emits
the generated Koko types, emits the HTTP adapter and exercises the generated
route through the real HTTP server.

This batch does not change transport ownership or Koko IDL semantics. The
generator now supports deterministic multi-operation JSON adapters; OpenAPI,
TypeScript clients and additional encodings remain separate roadmap items.

## Contract field-validation batch — 2026-12-18

Version-1 operations now declare request-field rules for required, optional and
defaulted values. The generated JSON adapter normalizes those defaults before
parsing the generated Koko IDL type and maps malformed, missing, unknown and
invalid input to stable structured 400 responses. The Echo contract exercises
all of these paths while preserving Koko IDL as the owner of WebIDL semantics.

## Multi-operation mapping batch — 2026-12-18

The generator now preserves source order across multiple HTTP operations and
emits typed adapters plus a compile-time checked route tuple. The Echo proof
binds both `echo` and `mirror`; the single-operation compatibility route is
retained. OpenAPI and TypeScript generation consume this mapping as separate,
deterministic tooling outputs.

## OpenAPI and TypeScript artifact batch - 2026-12-18

`tools/codegen/openapi-client.ts` now derives an OpenAPI 3.1 document and a
fetch-based TypeScript client from the same version-1 mapping. The generated
package remains outside the native runtime. `tools/codegen/check.ts` compares
fresh output with committed artifacts, while `client-check.ts` verifies both
mapped operations through a deterministic fetch double.

## Optional WebSocket adapter batch - 2026-12-18

Koko WebSocket is pinned at commit `de8e34c` and wrapped by
`src/runtime/websocket.zig`. The adapter exposes bounded post-upgrade protocol
state without taking ownership of sockets, TLS, deadlines or application
authentication. `websocket-check` exercises masked client input, unmasked
server output, borrowed event payload copying and output draining.

## Graceful shutdown controller batch - 2026-12-19

`src/runtime/server.zig` now exposes an application-owned
`ShutdownController` and `serveWithShutdown`. A request closes the listener,
wakes a blocked accept, stops admission and lets the existing worker pool drain
accepted tasks. The implementation is intentionally signal-source agnostic;
portable OS signal wiring and hard cancellation of active handlers remain
outside this batch.

## Typed transport merge

The contract gate now compiles and exercises an IDL fixture with GET,
HEAD and POST on the same parameterized route. OpenAPI and TypeScript checks
cover multi-method paths, URL encoding and unsuccessful HEAD responses.

## Package-resolved scaffolding

The CLI templates pin the IDL compiler, generate a typed health route and SDK,
and export artifacts explicitly. The CLI smoke covers local and remote package
resolution; generated artifacts are not required in the native source tree.

## Contextual contract-first PostgreSQL example

The example now uses generated IDL route mappings for database CRUD,
including PATCH, typed arrays, and structured application errors. The
generated SDK is exercised against a native server and a disposable
PostgreSQL service in a separate CI job.

## Pool recovery and time budgets

Connection establishment is outside the pool mutex, cancellation is checked
before acquisition, and optional idle-health checking retires dead handles.
The PostgreSQL example opts into bounded connect, statement and lock timeouts.

## Opaque credential provider

The security subsystem now offers a native bounded process-local bearer and
browser session adapter, keeping the generic Guard API unchanged. Explicit
per-route credential mode, expiration, revocation and CSRF checks precede
handler execution. Password and distributed identity integration are outside
the adapter boundary.

## Static asset manifest and multipart forms

The web subsystem now serves explicit asset manifests with GET/HEAD and
conditional response support, and the Taskboard consumes that API. The HTTP
subsystem gains a bounded borrowed multipart decoder with hostile-header and
truncation regressions; filesystem upload handling remains application-owned.

`http.form` now provides the corresponding bounded
`application/x-www-form-urlencoded` parser. It decodes browser `+` and `%HH`
escapes into caller-owned inline storage, rejects malformed/control input and
exposes thin `Context.parseForm` wrappers. See ADR-0054.

## Native drain, WebSocket upgrade and file download

Shutdown now closes admission and cancels queued/active I/O and cooperative
request tokens when its drain budget expires. Process signal bridging is
opt-in. A validated explicit HTTP upgrade transfers buffered I/O to the
existing Koko WebSocket adapter after application middleware. Borrowed file
responses support known length, HEAD, one range and bounded positional reads.

## Deployment secrets and restore drill

The PostgreSQL application now supports process-only configuration,
mounted-file secrets and a migration-only release command. The isolated CI
restore drill validates a fresh restored database through the generated SDK;
no native runtime dependency on external backup tooling is added.

Scaffold source lives only under `tools/cli/src/templates/project` (see
[ADR 0026](adr/0026-starter-project-layout.md)). HTTP generator templates remain
under `tools/templates`.

Finite socket timeouts remain runtime-owned. The Windows deadline guard is
joined before the operation releases its socket; see [ADR 0027](adr/0027-windows-socket-deadlines.md).

The optional OpenAPI explorer lives in `src/web/api_docs.zig`; applications
provide and mount the assets. See [ADR 0028](adr/0028-optional-openapi-explorer.md).

The PostgreSQL example owns its identity provisioning and record ownership
policy; see [ADR 0029](adr/0029-postgres-crud-owner-boundary.md).

The PostgreSQL example also owns durable create receipts and authenticated
write admission; see [ADR 0030](adr/0030-item-create-replay-and-write-admission.md).

Typed services use distinct per-type storage identities in optimized builds;
see [ADR 0031](adr/0031-service-token-identity.md).

The example owns database role grants and liveness/readiness wiring;
see [ADR 0032](adr/0032-release-roles-and-probes.md).

The high-level `Application` facade now provides `RouteGroup` registration with
compile-time prefixes, scoped middleware and named-route helpers. All helpers
forward to the existing builder and route index; no router, runtime or business
logic was duplicated. The batch is covered by the high-level facade test for
group dispatch, middleware composition and `urlFor`.
See [ADR 0033](adr/0033-high-level-route-groups.md).

The high-level facade also exposes `Application.withCors` and the stable
`CorsPolicy` type. It validates policy configuration during registration and
applies the existing `App.withCors` decorator after builder ownership transfer;
no second CORS implementation was introduced. See ADR-0034.

The testing subsystem now exposes `TestClient`/`TestResponse`, which execute
the real HTTP/1 adapter in memory and own parsed response bytes explicitly.
This removes repeated raw-reader/writer setup from application integration
tests without creating a second dispatcher. See ADR-0035.

The stable root now exposes `mountApiDocs(options)`, which mounts the existing
compile-time `web.api_docs` handler and its six documented assets without
making `core` depend on `web` or adding a second documentation/routing
implementation. The feature is opt-in and therefore disabled by default. See
ADR-0036.

The stable root now also exposes `installDatabase` and `mountHealthProbes`.
Database setup remains application-owned but gets canonical typed-service and
lifecycle registration, ordered migration/seed preparation and explicit
`/live`/`/ready` routes backed by runtime health state. No second pool or
health implementation was introduced. See ADR-0037.

Database preparation now has an explicit `migrate_on_start` policy. The
default preserves the existing high-level behavior, while production serving
can disable schema mutation and run the same ordered migrations through a
release-only command. See ADR-0045.

The high-level facade now forwards the existing observability hook and metrics
contracts into `Application.run`; the stable root can explicitly mount a
bounded Prometheus-compatible `/metrics` endpoint. This adds no second counter
or exporter implementation. See ADR-0038.

The native CLI `dev` command now owns child cleanup on watcher exit and emits
diagnostics for failed child startup and source scanning. Its polling/restart
behavior remains intentionally small; complete native host verification is
still a CLI checklist item. See ADR-0039.

Observability hooks now provide bounded JSON-line formatting for redacted
request records and framework events through a borrowed application writer.
The framework owns escaping and the no-query/header/body contract; applications
still own the output destination and lifecycle. See ADR-0040.

The CLI supervises generation and build/run trees and refreshes contract
artifacts on edits. CI and current evidence point to generated starter and
PostgreSQL application smoke tests following the retirement of the old
Taskboard and static minimal packages. See ADR-0041.

The repository production layout now owns a live libpq-backed service, app
migrations, opt-in seed, bearer authorization and generated versioned CRUD.
Pagination and filter policy live in the application. See ADR-0042.

The web subsystem now owns representation negotiation for optional prebuilt
gzip assets and bounded atomic storage for validated blobs. The optional
WebSocket adapter lets polling transports enable the existing codec heartbeat.
See ADR-0043 and ADR-0044.

## High-level context response helpers - 2026-12-22

The public request context now offers thin `text`, `html`, `json` and
`redirect` helpers and a borrowed `cookie` lookup. These delegate to the
canonical HTTP request/response contracts and preserve the existing allocator
and response ownership model; no second runtime or reflection layer was added.

Evidence: `src/middleware/context.zig`, `src/http/request.zig`,
`tests/unit/contracts.zig`, and ADR-0051.

## Typed context boundary adapters - 2026-12-22

`Context` now exposes borrowed header lookup, request-allocator-owned JSON
parsing, caller-owned bounded multipart parsing and thin file/stream response
constructors. The adapters do not add dispatch, reflection, persistence or a
second ownership model. See ADR-0055.

## Native CLI workflow and scaffold batch - 2026-12-22

The CLI now exposes `run`, `check`, `doctor`, and bounded non-overwriting
generators for route/module/middleware/service source leaves. It continues to
delegate build/test/generation to Zig and never edits the application
composition root. See ADR-0052.

## Native HTML rendering engine batch - 2026-12-22

src/web/template.zig adds a comptime-compiled template program with typed
field paths, escaped interpolation, optional values, conditionals, loops,
layout slots, component aliases, static pages and Writer/direct streaming
rendering. TrustedHtml and SafeUrl make the two sensitive interpolation
boundaries explicit. Runtime now releases optional stream state exactly once
after serialization. No HTTP parser, router, socket or application dispatch
implementation moved into the web subsystem. See ADR-0048.

The runtime cancellation path treats cancellation as terminal connection
shutdown and wakes both read/write directions before close. This fixes the
Windows threaded-backend case where receive-only shutdown left a blocked read
unjoined. See ADR-0059.

## Template context and stream ownership hardening - 2026-12-22

The rendering engine now uses lexical scope depth for nested loops and a
stateful compile-time HTML scanner for quoted, single-quoted, unquoted and
case-insensitive attributes. Script/style/event/srcdoc/tag-name contexts,
unsupported filters and SafeUrl composition fail with source coordinates.
`Response.deinit` closes the invalid/replaced response path before runtime
serialization takes ownership. StaticPage emits an ETag and revalidation
policy, and compile-fail fixtures cover the hostile template boundaries.

Verification for this batch: `node scripts/architecture.ts` (pending final
batch run), `zig build test --summary all` (155 passed, 2 skipped on Windows),
`node tests/compile_fail/run.js` (4 passed). See ADR-0049.

## Static page fail-closed batch - 2026-12-22

`template.StaticPage` now rejects interpolation and directive markers at
compile time instead of returning unresolved source bytes. The diagnostic
retains template line and column information, and the compile-fail suite now
covers the regression. Fully static pages keep their borrowed embedded body,
ETag and revalidation headers. See ADR-0053.

`StaticPage.responseWithContentType` now lets immutable XML/text resources use
the same compiled body, ETag and cache policy while leaving conditional-request
matching to the HTTP/static-resource adapter. See ADR-0056.

## Query decoding and inline storage ownership - 2026-12-22

The application list filter no longer performs a second URL decode after
`Context.query`; literal plus, percent, Unicode, spaces and encoded delimiters
now survive the framework boundary unchanged. `QueryParams` and `Form` store
offset/length ranges instead of self-referencing slices, reset before parsing
and clear on failure. Copy/reuse regressions cover the ownership contract.
See ADR-0057.

## Template root scope and lifecycle regression batch - 2026-12-22

Nested template resolution now keeps unshadowed root-model fields at depth zero
instead of falling back to the innermost loop type. The compile-time search
uses `std.mem.indexOfPos`, and the regression suite covers three nested loops,
typed components/partials, unknown nested fields and stream release on HEAD or
writer failure. See ADR-0058.

## Request read deadline - 2026-12-22

Request head and body reads now share one absolute deadline, and socket I/O
timeouts default to 10 seconds (ADR-0065). No module dependency or required
path changed, so `MODULE_MATRIX.json` is unchanged. Idle connections still
occupy a worker until the deadline.

Verified on Windows 10 with Zig 0.17.1: `zig build test` in Debug and
ReleaseSafe, `zig build fmt`, `node scripts/architecture.ts`, the smoke,
shutdown, CLI and WebSocket smoke scripts, `idl-check`, `websocket-check`,
`perf-test` and `perf-quick`. Linux and macOS were not run.

## Connection threads and response resources - 2026-12-23

Handler concurrency is now separate from connection concurrency, and file
responses have a release hook (ADR-0066). No module dependency or required path
changed.

Verified on Windows 10 with Zig 0.17.1: `zig build test` in Debug and
ReleaseSafe, `zig build fmt`, `node scripts/architecture.ts`, smoke, shutdown,
CLI and WebSocket smoke scripts, `idl-check`, `websocket-check`, `perf-test`,
`perf-quick` and `koko-app` unit tests. A sequential keep-alive comparison
showed no change (about 5.5k requests/s before and after). Throughput with a
new connection per request could not be measured: a Node control server showed
the same loopback connect timeouts on this host, which also failed
`koko-app/sdk-smoke.ts` on `main`. Linux and macOS were not run.

## Windows socket deadlines - 2026-12-23

Added `src/runtime/socket_windows.zig` inside the runtime module (ADR-0067). No
module dependency or required path changed.

## Exclusive listening socket - 2026-12-23

Added `src/runtime/listener.zig` (ADR-0068). `tools/cli` now imports that one
runtime file as a build module; it depends only on the standard library.

## UTF-8 contract strings - 2026-12-23

Upgraded the Koko-IDL revision and passed `--utf8-strings` in every build script
(ADR-0070). No module dependency or required path changed.

## Koko-IDL generated artifact synchronization - 2026-12-23

CI run `51259184011` exposed stale committed `koko-app` contract artifacts:
`zig build generate` added the compiler-owned `__koko_idl_BigInt` declaration to
both native contracts, and the existing CI drift check correctly stopped the
job. Koko-IDL is now pinned to remote commit
`7c399db14b21a8d2453f98cf5666854e29107370` with its exact package hash, and
the contracts were regenerated rather than edited manually (ADR-0072).

The root, application, example and CLI template lockfiles use the same pin.
Two consecutive generations produced identical SHA-256 values for contracts,
HTTP mappings, OpenAPI and TypeScript SDK artifacts. The IDL, Koko-app and
example tests passed with the new dependency; the CI generated-diff assertion
remains enabled.

## Runtime admission backlog - 2026-12-23

The listener previously used Zig's fixed kernel backlog of 128 even when the
runtime was configured for 128 connection threads plus a 256-entry task queue.
That boundary reproduced 51 `connect ETIMEDOUT` failures during a same-host
256-client benchmark. `serveWithShutdown` now derives a saturating backlog from
those existing budgets and passes it to the listener; handler concurrency,
thread count, queue ownership, socket lifecycle and timeout contracts remain
unchanged. See ADR-0073.

Evidence: KokoW `0ab112b`, `zig test src/runtime/listener.zig` (5/5),
`zig test src/runtime/socket.zig` (12/12), `zig test src/runtime/concurrent.zig`
(6/6), and the before/after run records in
`docs/PERFORMANCE_CONNECTION_THREADS_2026-12-23.md`.

## Parked idle connections - 2026-12-25

`runtime/parker.zig` watches connections that are waiting for a request, so
they no longer hold connection threads. It stays inside the runtime module and
adds no dependency. See ADR-0074.

Evidence, Zig 0.17.1: `zig build test` 209/209 in Debug and
ReleaseSafe on Windows x64 and on Alpine x86_64 under
WSL2; loopback HTTP smoke 7/7 on both; POSIX shutdown smoke on Linux;
WebSocket smoke on Windows. macOS was not run.

Same-host Debug measurement of the Koko website, before and after: with 200
silent connections a new request changed from reset to answered, also with
3000. At 500 keep-alive clients on Linux, failed requests changed from 28310 to
0 and throughput from about 6400-7600 to 9600 requests per second. At 10 to 190
clients throughput was within 8% of before; one client alone was 9-16% slower.

## Precomputed asset store - 2026-12-25

ADR-0075 adds `web.assets.Store` and `web.assets.version`, and makes
`assets.handler` compute each digest once. Ownership stays inside the web
module; no dependency edge changed.
