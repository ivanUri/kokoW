# Initial progress ledger

Baseline: 0.1.0-dev, Zig 0.17.1. This ledger tracks initial scope rather than
inventing a percentage for all possible framework capabilities.

### Performance Lab finalization and verified baseline - 2026-12-22

The Performance Lab now isolates resource monitoring in a child worker, uses
one absolute request deadline plus bounded drain/safety deadlines, records
attempted/completed/successful/error outcomes, in-flight concurrency, socket
reuse, open/closed load mode, spawn/listen/first-response startup, effective
configuration and SHA-256 artifact checksums. Validation covers status, body,
declared content length, media type, headers, JSON semantics, exact bytes and
checksums. Dynamic rendering includes loops, conditionals, escaping and
Unicode. Regression comparison requires a full compatible environment and
symmetric workload set, and reports median/MAD/CV/error-rate evidence.

| Command / run | Result |
|---|---|
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |
| `node --experimental-strip-types --test benchmarks/performance/tests/*.test.ts` | PASS: 16/16 tests |
| `zig build perf-test` | PASS: 16/16 TypeScript performance tests |
| `zig build perf-app -Doptimize=ReleaseFast` | PASS: native adapter build on Windows x64, Zig 0.17.1 |
| `zig build perf-quick` | PASS: run `2026-12-22T16-21-10-514Z_kokow_win32_c4bb8253`, 21 observations, 104,976 successful requests, zero errors |
| verified baseline | PASS: `2026-12-22T12-43-29-091Z_kokow_win32_3ca1c340`, clean commit `d73dc02`, 80 observations, zero failures |
| monitoring A/B | PASS: monitor-on 12 samples/200.74ms stop overhead; monitor-off 0 samples/0ms overhead |
| open-loop smoke | PASS: offered 500 req/s, 499 attempted, 494.18 successful req/s, achieved concurrency 8/10 |
| standard scope | FAIL is retained: 25 observations; stable workloads clean, sustained closed-loop connection-churn had 34 timeouts and chunked echo had 1 timeout |
| stress smoke | FAIL is retained: concurrency 50, 42 request-deadline timeouts in 18,833 attempted requests |
| endurance smoke | concurrency 10 had 2 deadline timeouts; concurrency-1 control PASS with cleanup and zero errors |
| low-rate churn control | PASS: open-loop connection churn at 100 req/s |

The baseline is a Windows x64 loopback evidence artifact, not a production
SLA. Full 30-second standard, 10/30/60-minute endurance, Linux/macOS runs,
target deployment budgets and third-party adapter numbers remain `NOT_RUN` or
`NOT_SUPPORTED` until actually executed with pinned environments.

### Performance Lab adapter/core completion - 2026-12-22

The adapter runner now executes every runnable pack through one structured
manifest pipeline and contract v4. http.zig completed a 21-observation Windows
contract run with valid evidence/checksums, and KokoW completed a 21-observation
quick run with 104,976 successful requests. A separate cross-framework command
produced a verified three-repetition KokoW/http.zig comparison with monitoring
and RSS evidence. Tokamak is retained as a Linux/macOS-only source pack on this
Windows host; zzz, Zinc, Jetzig and Zap retain explicit blockers.

The timeout investigation found idle keep-alive worker starvation in the
connection-per-worker loop. Runtime tasks now requeue one keep-alive connection
after each request with one owner/release path. Native tests and post-fix
concurrency-100/stress evidence pass with zero request timeouts. Connection
churn still records Windows/client `connect ETIMEDOUT` failures when creating
thousands of close-per-request sockets; those runs remain FAIL evidence and are
not promoted. See `docs/PERFORMANCE_LAB_FINALIZATION.md` and ADR-0064.

### Checklist reconciliation - 2026-12-22

The checklists were pruned to retain only work that is genuinely open. The
repository E2E-suite item was removed from `PRODUCTION_CHECKLIST.md` after the
hosted `postgres-crud` and `staged-rollout` jobs passed API/auth, database,
restart, recovery, browser API and graceful shutdown coverage. The framework
heartbeat wording was split: poll-driven `Session.enableHeartbeat`/`tick` is
implemented and tested, while application reconnect/resubscription/lifecycle
policy remains open. The SSR roadmap line was removed because the native
template engine now provides buffered and streaming SSR APIs with compile-time
escaping/safety tests.

The remaining checklist items are target/deployment or product decisions:
public TLS/DNS, identity providers, target backup/rotation/rollback, target
hardware SLA, production security audit, upload policy, WebSocket reconnect
policy, privacy/deletion and real target deployment. They remain in the
checklists and `CONTINUE.md`; no local or disposable CI result is promoted to
production evidence.

### Native HTML rendering engine - 2026-12-22

P0 foundation is implemented in src/web/template.zig. Template source is
compiled into bounded operations at comptime, typed field paths are validated
before build, static fragments are embedded, ordinary values are HTML-escaped,
raw markup requires TrustedHtml, URL attributes require SafeUrl, and the
renderer writes directly to a caller-owned std.Io.Writer. renderAlloc and
Response.html cover buffered SSR; streaming uses Response.streaming with
allocator-owned state released by the Runtime response serializer. Application
integration and benchmark evidence remain separate checkpoints.

| Command | Result |
|---|---|
| node scripts/architecture.ts | PASS: 0 errors, 0 warnings |
| zig test src/root.zig --test-filter "typed templates" | PASS: 9/9 filtered root-graph tests on Windows x64, Zig 0.17.1 |
| zig test src/root.zig --test-filter "safe URLs are required" | PASS: 8/8 filtered root-graph tests on Windows x64, Zig 0.17.1 |
| zig test src/root.zig --test-filter "layout composition" | PASS: 8/8 filtered root-graph tests on Windows x64, Zig 0.17.1 |

| ID | Requirement | State | Evidence |
|---|---|---|---|
| BASE-01 | Package / runnable demo | VERIFIED | build.zig |
| BASE-02 | Request/response and JSON | VERIFIED | src/http/request.zig and src/http/response.zig tests |
| BASE-03 | Routing & conflicts | VERIFIED | src/routing/matcher.zig and src/core/application.zig tests |
| BASE-04 | Middleware & HTTP errors | VERIFIED | src/middleware/chain.zig and src/core/application.zig tests |
| BASE-05 | Bounded HTTP/1 adapter | VERIFIED | src/runtime/server.zig and tests/integration/http_server.zig |
| BASE-06 | Loopback end-to-end | VERIFIED | scripts/smoke.ts |
| BASE-07 | Generated Koko IDL typed route | VERIFIED | examples/koko-api/contracts/echo_test.zig |
| BASE-08 | Native platform CI | CONFIGURED | .github/workflows/ci.yml |
| P0-09 | Deadlines, cancellation and concurrent transport | IMPLEMENTED | src/runtime/socket.zig, src/runtime/concurrent.zig and src/runtime/server.zig tests; no fixed load SLA |
| P0-10 | Streaming, chunked framing and keep-alive | IMPLEMENTED | src/http/http1/root.zig and tests/integration/http_server.zig; trailers/HTTP/2 remain out of scope |
| P0-11 | Fault, fuzz, security and load gates | IMPLEMENTED | `zig build test`, `tests/{unit,conformance,security,fuzz}`, `benchmarks/http.ts`; benchmark baseline recorded below |

### Bounded query decoding - 2026-12-22

The routing parser now decodes `%HH` and `+` values into fixed request-scoped
storage, rejects malformed/control input before dispatch, and exposes decoded
values through `Context.query`. Pair count and decoded byte limits remain
explicit in `src/routing/path.zig`.

| Command | Result |
|---|---|
| `zig fmt src/routing/path.zig src/middleware/context.zig src/core/application.zig tests/unit/contracts.zig` | PASS: Zig 0.17.1 |
| `zig build test --summary all` | PASS: 156/158, 2 existing Windows pipe-disconnect skips |
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |

### High-level context response helpers - 2026-12-22

Handlers can now use `ctx.text`, `ctx.html`, `ctx.json`, `ctx.redirect` and
`ctx.cookie` while retaining direct access to low-level request/response APIs.
The helpers are additive thin wrappers and use the existing dispatch allocator
and response ownership rules.

### Native CLI workflow and scaffold batch - 2026-12-22

The native CLI now has `run`, `check`, `doctor`, and non-overwriting source
generators for route/module/middleware/service leaves. It remains a thin Zig
build orchestrator and does not add a package manager or runtime dependency.

| Command | Result |
|---|---|
| `zig fmt tools/cli/src/main.zig` | PASS: Zig 0.17.1 |
| `zig build` and `zig build cli` | PASS: Windows x64 |
| `kokow --help`, `kokow doctor`, `kokow check` | PASS; architecture check reports 0 errors and 0 warnings |
| native generator smoke for route/module/middleware/service plus duplicate-file rejection | PASS |

| Command | Result |
|---|---|
| `zig fmt src/middleware/context.zig src/http/request.zig tests/unit/contracts.zig` | PASS: Zig 0.17.1 |
| `zig build test --summary all` | PASS: 159/161, 2 existing Windows pipe-disconnect skips |
| `zig build -Doptimize=ReleaseSafe test --summary all` | PASS: 159/161, 2 existing Windows pipe-disconnect skips |
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |

A test state may be promoted to VERIFIED only with a recorded command, toolchain,
platform and actual test result; CI configuration is not a passing CI run.

## Developer experience and contract-first batch — 2026-12-19

This batch adds the high-level `w.Application` facade over the existing builder
and runtime, a native Zig `kokow` CLI with embedded minimal/API/fullstack
templates, a bounded polling `dev` loop, and a framework-agnostic frontend
JSON transport. Contract metadata now carries path/query parameters, rejects
GET/HEAD JSON bodies, and generated clients handle bodyless requests and 204
responses. The koko-api example owns the active proof contract because the
previous `examples/contracts` and Taskboard trees were already deleted in the
worktree before this batch.

| Command | Result |
|---|---|
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |
| `node tools/codegen/check.ts` | PASS: deterministic Zig/OpenAPI/TypeScript output |
| `node tools/codegen/client-check.ts` | PASS: generated client compatibility double |
| `git diff --check` | PASS |
| `zig build`, `zig build test`, `zig build fmt` | PASS on Windows x64 with Zig 0.17.1; pre-existing example deletions remain preserved |

Linux and macOS native compile and host smoke verification remain required
before marking the CLI and facade cross-platform `VERIFIED`; this workspace has
Windows x64 evidence only.

## High-level route-group and Windows test-gate batch - 2026-12-19

The core facade now exposes compile-time `Application.group` registration with
scoped middleware, named route helpers for all primary HTTP methods and runtime
URL generation coverage. The Windows socket suite also avoids claiming positive
timed network I/O that Zig 0.17.1's AFD backend cannot safely complete; the two
backend-dependent tests are explicit skips while immediate deadlines and
cooperative cancellation remain exercised.

| Command | Result |
|---|---|
| `zig test src/root.zig` | PASS: 106 passed, 2 skipped, 0 failed on Windows x64 |
| `zig build test --summary all` | PASS: 132/134 passed, 2 skipped on Windows x64 |
| `zig test src/root.zig --test-filter "high-level route groups"` | PASS |
| `zig fmt --check src/core/high_level.zig src/root.zig` | PASS |
| `node -e JSON.parse(MODULE_MATRIX.json)` | PASS |

The two skips are limited to positive timed network I/O and joined deadline
guard tests on Windows; POSIX coverage remains required in native CI.

## In-memory TestClient batch - 2026-12-19

`kokow.TestClient` now drives the production HTTP/1 dispatcher in memory and
returns an owned `TestResponse` with parsed status, headers and body. It covers
GET/POST request construction, automatic Host/content-length headers and real
wire response parsing. See ADR-0035.

| Command | Result |
|---|---|
| `zig test src/root.zig --test-filter "TestClient exercises"` | PASS |

## Framework maturity core batch - 2026-12-19

This batch closes the generated-project happy path and strengthens the public
contract boundary. `kokow new` now embeds a health mapping, creates contract
and generated-artifact directories, and wires a real `generate` build step.
The generated native adapter binds declared path/query values into the native
request value; GET/HEAD body rejection and 204 generation remain validated by
the existing mapping checks. `Application.runWithShutdown` exposes the same
canonical runtime with an application-owned drain controller.

| Command | Result |
|---|---|
| `zig build fmt` | PASS: Zig 0.17.1 |
| `zig build test --summary all` | PASS: 100/100 tests on Windows x64 |
| `zig build -Dwith-idl=true idl-check --summary all` | PASS: 1/1 generated contract test |
| `node tools/codegen/check.ts` | PASS: deterministic output plus path/query binding assertion |
| `node tools/codegen/client-check.ts` | PASS |
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |
| `kokow new` + `generate/build/test` | PASS: minimal, api and fullstack templates with local framework path |

The CLI template smoke used `--framework-path F:/koko-project/kokoW`, Zig
0.17.1 and Node 22 on Windows x64. The default remote dependency is suitable
for `new`/`dev`; standalone contract generation needs either a checked-out
framework path or a future packaged codegen toolchain.

## Upstream production-gate audit - 2026-12-19

The pulled production batch adds the signal-aware lifecycle, bounded drain,
native upgrade/download/multipart contracts, credentials/CSRF policy, API
documentation opt-in, PostgreSQL CRUD/recovery examples and release-smoke
scripts. On this Windows workspace the executable gates completed as follows:

| Command | Result |
|---|---|
| `zig build test --summary all` | PASS: 132/132 |
| `zig build test -Doptimize=ReleaseSafe --summary all` | PASS: 132/132 |
| `zig build -Dwith-idl=true idl-check --summary all` | PASS: 2/2 |
| `zig build -Dwith-websocket=true websocket-check --summary all` | PASS: 2/2 |
| `examples/koko-api: zig build test -Doptimize=ReleaseSafe` | PASS: 11/11 |
| `node scripts/cli-smoke.ts --local-only` | PASS: minimal/API/fullstack |
| `node scripts/shutdown-smoke.ts` | PASS: Windows-specific signal smoke is skipped; native controller coverage runs in Zig tests |
| `node scripts/websocket-smoke.ts` | PASS: rejected upgrades plus real TCP 101/frame/close flow |
| `node tools/codegen/check.ts` and `client-check.ts` | PASS |

`node scripts/progress.ts` and `node scripts/architecture.ts` remain BLOCKED
in this local worktree because the pre-existing deletions under
`examples/minimal`, `examples/taskboard` and `examples/contracts` remove paths
listed as evidence. Those user changes were preserved and not restored by this
audit. Linux/macOS native runs, public DNS/certificate renewal, production
backup/rotation and staging rollback remain deployment gates, not claims made
by this Windows run.

## Architecture-first migration — 2026-12-18

Feature development is paused while the repository shape is locked against
reference commit `8840411`. Root implementation files were removed after the
real implementations moved to canonical subsystem paths. The public
`src/root.zig` facade preserves `kokow` imports while runtime dispatches
through `runtime.Dispatcher`.

| Command | Result |
|---|---|
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |

| `zig build test --summary all` | PASS: 48 framework + 3 integration tests |
| `zig build fmt` | PASS |
| `zig build -Doptimize=ReleaseSafe test --summary all` | PASS |
| `zig build` in `examples/minimal` | PASS |
| Taskboard tests/build/smoke | PASS |
| `zig build -Dwith-idl=true idl-check` | PASS |
| Windows cross-build | PASS; native hosted runner remains CI evidence |

## OpenAPI and TypeScript artifact batch - 2026-12-18

Platform: Windows x64, Zig 0.17.1, Node 22.23.5.

The stable multi-operation mapping now produces committed OpenAPI 3.1 and
TypeScript client artifacts under `packages/client-ts`. The generated client
uses the platform fetch API and preserves the `/echo` and `/mirror` operation
paths and methods without entering the Zig runtime.

| Command | Result |
|---|---|
| `node tools/codegen/openapi-client.ts ...` | PASS: OpenAPI and TypeScript artifacts generated |
| `node tools/codegen/check.ts` | PASS: deterministic output and committed-artifact drift check |
| `node tools/codegen/client-check.ts` | PASS: both generated operations exercised with fake fetch |
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |
| `zig build fmt` | PASS |
| `zig build test --summary all` | PASS: cached debug taxonomy test suite |
| `zig build test -Doptimize=ReleaseSafe --summary all` | PASS: cached ReleaseSafe taxonomy test suite |
| `zig build -Dwith-idl=true idl-check --summary all` | PASS: 2 generated operations, 1/1 contract test |

## Optional WebSocket adapter batch - 2026-12-18

Koko WebSocket is pinned at commit `de8e34c` and integrated only as an opt-in
post-upgrade protocol adapter. KokoW/application code still owns HTTP upgrade
I/O, sockets, TLS and concrete credential verification; the generic auth gate
and request-principal propagation are framework-provided.

| Command | Result |
|---|---|
| `zig build fmt` | PASS |
| `zig build -Dwith-websocket=true websocket-check --summary all` | PASS: 2/2 adapter tests |
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |

## Graceful shutdown controller batch - 2026-12-19

`server.serveWithShutdown` now accepts an application-owned
`ShutdownController`. Requesting shutdown closes the listener to wake a blocked
accept, rejects the connection/admission race, and drains accepted worker-pool
tasks. The controller deliberately does not install process-global signal
handlers or forcefully terminate active application code.

| Command | Result |
|---|---|
| `zig build fmt` | PASS |
| `zig build test --summary all` | PASS: 69/69 tests at this batch |
| `zig build test -Doptimize=ReleaseSafe --summary all` | PASS: 69/69 tests at this batch |
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |

## Authentication and authorization gate batch - 2026-12-19

`security.auth.Guard` and `security.auth.require` now provide a generic,
application-owned identity boundary. The middleware fails closed when the guard
is absent, returns 401 for missing/invalid credentials, returns 403 for denied
authorization, and exposes the authorized principal to the handler.

| Command | Result |
|---|---|
| `zig build fmt` | PASS |
| `zig build test --summary all` | PASS: 73/73 tests |
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |

## Bounded rate-limit gate batch - 2026-12-19

`security.rate_limit.Limiter` now provides fixed-capacity, application-keyed
windows with expired-slot reuse. `security.rate_limit.enforce` fails closed
without a policy and returns stable `429`/`Retry-After` responses. Distributed
coordination, key trust and telemetry remain application-owned.

| Command | Result |
|---|---|
| `zig build fmt` | PASS |
| `zig build test --summary all` | PASS: 75/75 tests |
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |

## Operational core instrumentation batch - 2026-12-19

The runtime now provides a borrowed monotonic `req-*` ID, emits it as
`x-request-id`, records only method/path/status/duration metadata, and updates
process-local atomic metrics. `HealthState` transitions through starting,
ready, draining, stopped and failed so an application or service manager can
implement probes without inspecting application state.

| Command | Result |
|---|---|
| `zig build fmt` | PASS |
| `zig build test --summary all` | PASS: 79/79 tests |
| `zig build test -Doptimize=ReleaseSafe --summary all` | PASS: 79/79 tests |
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |
| `node tools/codegen/check.ts` | PASS |
| `node tools/codegen/client-check.ts` | PASS |
| `zig build -Dwith-idl=true idl-check` | PASS: 1/1 contract test |
| `zig build -Dwith-websocket=true websocket-check` | PASS |

## Route completeness and CORS batch - 2026-12-19

Routing now supports validated named routes, trailing wildcard capture with
static/parameter/wildcard precedence, safe reverse URL generation, automatic
`OPTIONS/Allow`, and explicit CORS origin/method/header preflight validation.

| Command | Result |
|---|---|
| `zig build fmt` | PASS |
| `zig build test --summary all` | PASS: 85/85 tests |
| `zig build test -Doptimize=ReleaseSafe --summary all` | PASS: 85/85 tests |
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |
| `node tools/codegen/check.ts` | PASS |
| `node tools/codegen/client-check.ts` | PASS |
| `zig build -Dwith-idl=true idl-check` | PASS: 1/1 contract test |
| `zig build -Dwith-websocket=true websocket-check` | PASS |

## Safe path normalization and compiled route index batch - 2026-12-19

Routing now decodes only RFC3986 unreserved path bytes, preserves encoded
reserved delimiters such as `%2F`, exposes a fixed-capacity query parser, and
builds an immutable specificity-ordered route index owned by `Runtime`.

| Command | Result |
|---|---|
| `zig build fmt` | PASS |
| `zig build test --summary all` | PASS: 90/90 tests |
| `zig build test -Doptimize=ReleaseSafe --summary all` | PASS: 90/90 tests |
| `zig build` | PASS |
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |
| `node tools/codegen/check.ts` | PASS |
| `node tools/codegen/client-check.ts` | PASS |
| `zig build -Dwith-idl=true idl-check` | PASS: 1/1 contract test |
| `zig build -Dwith-websocket=true websocket-check` | PASS |

## Vendor-neutral database engine batch - 2026-12-19

The integrations boundary now provides a reusable database engine contract:
bounded connection pools and leases, typed query values/results, stable error
mapping, transaction commit/rollback, ordered idempotent migration callbacks,
and `Database.install(&builder)` for typed-service and Runtime lifecycle wiring.
No vendor client is bundled into the default dependency-light build.

| Command | Result |
|---|---|
| `zig build fmt` | PASS |
| `zig build test --summary all` | PASS: 95/95 tests |
| `zig build test -Doptimize=ReleaseSafe --summary all` | PASS: 95/95 tests |
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |

## PostgreSQL curl API batch - 2026-12-19

Added an optional real PostgreSQL `libpq` adapter using Zig 0.17
`translate-c`, plus `examples/koko-api` with startup migrations and
health/list/create/get/delete endpoints. The local PostgreSQL service accepted
the supplied credential, completed migrations and passed the live CRUD smoke.

| Command | Result |
|---|---|
| `zig build fmt` | PASS |
| `zig build test -Doptimize=ReleaseSafe --summary all` | PASS: 95/95 framework tests |
| `examples/koko-api: zig build -Doptimize=ReleaseSafe` | PASS |
| `examples/koko-api: zig build test -Doptimize=ReleaseSafe --summary all` | PASS: 2/2 tests |
| `examples/koko-api: wrong-password startup` | PASS: fails closed with `ConnectionFailed` |
| `pg_isready -h 127.0.0.1 -p 5432` | PASS: server accepting connections |
| Live migration + curl CRUD | PASS: health 200, create 201, list/get 200, delete 204 |

## Environment configuration batch - 2026-12-19

Added `w.env.Environment` as a core startup configuration primitive. It loads
the process environment first, fills missing values from an optional bounded
`.env`, and keeps `.env` out of Git while examples commit `.env.example`.

| Command | Result |
|---|---|
| `zig build test -Doptimize=ReleaseSafe --summary all` | PASS: 98/98 tests |
| `examples/koko-api: zig build test -Doptimize=ReleaseSafe --summary all` | PASS: dotenv/config tests included |
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |

## Native performance API batch - 2026-12-19

Added deterministic `/bench/*` routes to `examples/koko-api` and a native-server
benchmark harness at `benchmarks/koko-api.ts`. The default baseline measures
static plaintext, JSON serialization, bounded CPU work and bulk JSON response;
the PostgreSQL round-trip remains a separate endpoint because dependency
latency is host-sensitive.

| Command | Result |
|---|---|
| `zig build -Doptimize=ReleaseFast` in `examples/koko-api` | PASS |
| `node benchmarks/koko-api.ts --iterations 100 --concurrency 32 --warmup 10` | PASS: 4 workloads, local Windows x64 run |
| Baseline sample | 2.47k req/s plaintext, 2.56k JSON, 3.26k CPU, 3.14k bulk; p95 8.25–10.66 ms |

## Trace propagation and runtime metrics batch - 2026-12-19

The operational core now validates W3C `traceparent`, propagates trace/span
identifiers into `Context` and request records, and tracks accepted/active
connections, queued tasks, queue rejection and timeout counters. Health also
provides safe liveness/readiness response helpers for application routes.

| Command | Result |
|---|---|
| `zig build fmt` | PASS |
| `zig build test --summary all` | PASS: 81/81 tests |
| `zig build test -Doptimize=ReleaseSafe --summary all` | PASS: 81/81 tests |
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |
| `node tools/codegen/check.ts` | PASS |
| `node tools/codegen/client-check.ts` | PASS |
| `zig build -Dwith-idl=true idl-check` | PASS: 1/1 contract test |
| `zig build -Dwith-websocket=true websocket-check` | PASS |

Canonical evidence is tracked in `docs/architecture/STRUCTURE.md`,
`MODULE_MATRIX.json`, `MIGRATION_REPORT.md` and the ADR records. Deferred work
remains explicit: TLS/auth providers, native WebSocket upgrade I/O, HTTP/2,
frontend integration and concrete external integrations.


## Local verification — 2026-12-18

Platform: Linux x86_64; official Zig 0.17.1 archive SHA-256 verified before use.

| Command | Result |
|---|---|
| zig build fmt | PASS |
| zig build test --summary all | PASS: 11/11 |
| zig build test -Doptimize=ReleaseSafe --summary all | PASS: 11/11 |
| zig build | PASS: native demo |
| zig build -Dtarget=x86_64-windows-gnu | PASS: cross-compile only |
| zig build -Dtarget=aarch64-macos | PASS: cross-compile only |
| python3 scripts/smoke.py | PASS: 7/7 localhost HTTP checks |
| zig build -Dwith-idl=true idl-check | PASS: 1/1 contract-specific test (two wire cases) |

IDL dependency pinned at 1a238faf5827dce34d6dbd7dffa839b1c3ff459f,
package hash verified with Zig's fetch command. The tested generated contract
drives a native handler; route mapping is still explicit and no automatic REST
generator or V8 binding is claimed.

Remote macOS/Windows CI results and throughput benchmarks are not yet verified.
Production deployment remains blocked by connection concurrency and deadlines,
streaming/framing coverage, load/failure testing, and
security hardening. No library license has been selected by the owner.

## Real application proof — 2026-12-18

Taskboard in `examples/taskboard` is an independent package consuming the
KokoW module through a local path dependency. An installed native executable
serves embedded HTML/CSS/JavaScript and a bounded in-memory CRUD task API.

| Command (from examples/taskboard) | Result |
|---|---|
| zig build test --summary all | PASS: 3/3 (store and framework dispatch) |
| zig build test -Doptimize=ReleaseSafe --summary all | PASS: 3/3 |
| zig build | PASS: native executable |
| python3 smoke.py | PASS: 21/21 HTTP checks plus restart reset |

Platform: Linux x86_64, Zig 0.17.1. Added the application tests to the
existing native CI matrix; remote results are unverified. This is a real
application slice, not a change to the P0 denominator. The app's task routes
remain handwritten. No database or browser persistence; limits and
production restrictions are documented in the example README.

The frontend script passed `node --check src/web/app.js`. The optional browser
test is configured in a separate Ubuntu CI job. Local execution was blocked
by a missing Chromium binary and the browser download returning HTTP 403;
no browser-interaction pass is claimed.

## TypeScript migration — 2026-12-18

All four Python scripts were replaced by TypeScript. The Taskboard frontend is
now `src/web/app.ts` in the example; Zig invokes a Node 24 build-only script
to embed generated JavaScript. The core remains Zig-only; its normal native
library build does not require Node or npm. The example build requires Node;
running the compiled example does not. TypeScript and Playwright development
tools are pinned in the example package lock.

Linux x86_64, Zig 0.17.1, Node 24.24.0, TypeScript 5.9.3:

| Command | Result |
|---|---|
| zig build test --summary all (root) | PASS: 11/11 |
| node scripts/smoke.ts | PASS: 7/7 |
| node scripts/progress.ts --json | PASS: same 7/11 verified, 1 configured, 3 missing |
| zig build test --summary all (Taskboard) | PASS: 3/3 |
| zig build test -Doptimize=ReleaseSafe --summary all (Taskboard) | PASS: 3/3 |
| zig build (Taskboard) | PASS: embedded TypeScript-built browser asset |
| node smoke.ts (Taskboard) | PASS: 21/21 plus restart reset |
| npm run typecheck (Taskboard) | PASS: frontend and tooling strict typechecks |
| CHROMIUM_PATH=/tmp/chromium npm run browser (Taskboard) | PASS: real desktop/mobile CRUD, filtering, reload and safe text rendering |

The last test used a temporary Chromium 158.0.1 binary from the
@sparticuz/chromium npm package because the Playwright CDN was blocked.
It is not a project dependency; CI uses Playwright's managed Chromium.
No Python is needed by the current demo, repository scripts or workflows.
The earlier Python commands above are retained only as historical evidence.

## Architecture foundation batch — 2026-12-18

The current batch adds a real composition layer rather than empty target
directories. `ApplicationBuilder` owns the frozen runtime tables; modules are
validated as a dependency graph; services are typed, non-owning pointers; and
startup/shutdown hooks have explicit state transitions. `App.init` remains
compatible for small applications.

Taskboard now registers its task module through the builder, injects its store
through `Context.service`, and composes `/api` routes with route groups. A
minimal Zig-only application demonstrates that optional layers are not
required.

| Command | Result |
|---|---|
| zig build test --summary all | PASS: 13/13 |
| zig build test --summary all (Taskboard) | PASS: 3/3 |
| zig build (Taskboard) | PASS: native executable and TypeScript asset |
| node smoke.ts (Taskboard) | PASS: 21/21 plus restart reset |
| zig build (examples/minimal) | PASS: native executable |
| GET http://127.0.0.1:8082/ (examples/minimal) | PASS: expected response |

Architecture and feature status are tracked independently in
`docs/FEATURE_MATRIX.json`. Remaining runtime gaps are sequential transport,
socket-level deadlines, interruptible cancellation, concurrency, security
adapters, generated HTTP bindings and benchmark evidence.

## Architecture hardening and request-scope batch — 2026-12-18

This batch hardens the composition foundation and makes the first runtime
contract executable. Builder transfers validate before ownership moves and
release partially transferred allocations on failure. Lifecycle shutdown is
retryable after cleanup errors; module graphs validate before configuration;
service type identity is independent of diagnostic type names. The HTTP
adapter now creates `RequestScope` and passes cancellation/deadline contracts
into `Context`.

This does not promote the P0 concurrency requirement: the server remains a
blocking, one-request-per-connection adapter and no socket read/write timeout
or load result is claimed.

| Command | Result |
|---|---|
| `zig build test --summary all` | PASS: 29/29 |
| `zig build -Doptimize=ReleaseSafe test --summary all` | PASS: 29/29 |
| `zig build fmt` | PASS |
| `zig build && node scripts/smoke.ts` | PASS: 7/7 |
| Taskboard `zig build test` and ReleaseSafe | PASS: 3/3 each |
| Taskboard `node smoke.ts` | PASS: 21/21 plus restart reset |
| `zig build` in `examples/minimal` | PASS |
| `zig build -Dwith-idl=true idl-check --summary all` | PASS: 1/1 test, 6/6 build steps |
| `node scripts/progress.ts --json` | PASS: 12 feature records; dependency/evidence checks enabled |

Platform: Darwin arm64, Zig 0.17.1, Node 22.19.0. Cross-platform CI and
browser E2E remain unverified in this batch.

## Ownership and Windows CI hardening — 2026-12-18

The builder's route ownership rollback now has one cleanup path when the
middleware `ArrayList` transfer fails. The previous path freed the transferred
route slice manually and then let its `errdefer` free it again. The allocation
failure test now exercises both route and middleware transfers.

The native CI matrix builds and tests the root package, builds the minimal
example, and builds/tests Taskboard on Windows. Unix-only loopback smoke steps
are explicitly limited to non-Windows runners because the shared harness uses
POSIX signal names for child termination. Windows therefore receives compile
and test coverage without depending on that process-control behavior.

| Command | Result |
|---|---|
| `zig test src/root.zig --test-filter "builder is failure-safe"` | PASS: 2/2 |
| `zig test src/core/lifecycle.zig` | PASS: 3/3 |
| `zig build test --summary all` | BLOCKED: unrelated uncommitted `src/runtime/concurrent.zig:333` compile error |
| `zig build test -Doptimize=ReleaseSafe --summary all` | BLOCKED: same unrelated compile error |
| `zig build -Dtarget=x86_64-windows-gnu` | PASS: cross-build |
| `zig test src/root.zig -target x86_64-windows-gnu --test-no-exec` | BLOCKED: same unrelated compile error |
| `zig build -Dtarget=x86_64-windows-gnu` in `examples/minimal` | PASS: cross-build |
| `zig build test --summary all` in `examples/taskboard` | PASS: 3/3 |
| `zig build -Dtarget=x86_64-windows-gnu` in `examples/taskboard` | PASS: cross-build |

Platform: Darwin arm64, Zig 0.17.1. A native Windows runner result remains
unverified locally; the workflow is the source of truth for that platform.
At the time of that batch, root verification was blocked by a concurrent
runtime change outside the batch's permitted write scope; it was preserved
rather than silently modified.
The loopback smoke harness, concurrent transport, socket deadlines and
streaming remain outside this ownership/CI batch.

## HTTP/1 streaming primitives — 2026-12-18

The canonical src/http/http1/root.zig module provides a transport-independent
request-loop policy, safe response framing plans, pull-based response body
streaming, and a fixed-capacity mutex-protected byte buffer. HTTP/1.1
streaming selects chunked framing; HTTP/1.0 streaming is close-delimited.
Keep-alive is allowed only for self-delimited responses and is bounded by
request limits and connection tokens. ResponseStream.prepare/commit lets an
adapter retain a frame while its output sink applies backpressure.

The later integration also moved the Taskboard example store to synchronized
value/snapshot operations so the concurrent adapter does not expose mutable
internal task pointers across workers.

This paragraph records the primitive's original standalone state; the
integration batch below now exercises keep-alive, streaming, chunked request
bodies, and concurrent socket serving through `src/server.zig`.

| Command | Result |
|---|---|
| zig test src/http/http1/root.zig | PASS: 4/4 |
| zig test src/http/http1/root.zig -target x86_64-windows-gnu --test-no-exec | PASS |
| zig build test --summary all | PASS |
| zig build test -Doptimize=ReleaseSafe --summary all | PASS: 38/38 |
| zig build fmt | PASS |

Platform: Darwin arm64, Zig 0.17.1. This historical primitive batch was later
exported through `src/root.zig` and integrated by the concurrent HTTP runtime
batch below.

## Concurrent HTTP runtime integration — 2026-12-18

The runtime primitives are now integrated into `server.serve`: accepted
connections transfer ownership to a bounded worker pool, queue saturation
closes new work instead of growing without limit, and each worker uses the
deadline-aware socket reader/writer. HTTP/1 connections reuse only when the
request and response are self-delimiting; fixed bodies, chunked request bodies,
chunked response streaming, and bounded per-connection request counts are
covered by wire tests.

Windows CI no longer skips loopback smoke. The Node harness uses platform-safe
child termination, while native Windows compile/test coverage remains in the
matrix.

| Command | Result |
|---|---|
| `zig build test --summary all` | PASS: 44/44 |
| `zig build -Doptimize=ReleaseSafe test --summary all` | PASS: 44/44 |
| `zig build && node scripts/smoke.ts` | PASS: 7/7 |
| Taskboard tests, build and `node smoke.ts` | PASS: 3/3, 21/21 plus restart reset |
| `zig build -Dtarget=x86_64-windows-gnu` | PASS: native artifact cross-build |
| `zig test src/runtime/socket.zig` | PASS: 4/4 local socket tests |
| `zig test src/http/http1/root.zig` | PASS: 4/4 framing/backpressure tests |
| `node scripts/progress.ts --json` | PASS: architecture/implementation matrix validation |

Platform: Darwin arm64, Zig 0.17.1, Node 22.19.0. Historical baseline; the
current Windows verification is recorded in the latest batch sections above.

## CI repair — 2026-12-18

Baseline 30e15ef, workflow 50270583820: Windows failed at `zig build fmt`
and browser CI failed at strict TypeScript checking with TS2322 in the
architecture validator. Added explicit LF attributes for Zig/ZON and other
source text, and fixed the two void-returning diagnostic callbacks.
No framework runtime behavior or subsystem boundary changed.

| Check | Result |
|---|---|
| Windows-style Git checkout (`core.autocrlf=true`) | Reproduced CRLF in 55/55 Zig/ZON files; fixed checkout: 0/55 CRLF |
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |
| `node scripts/progress.ts` | PASS |
| Taskboard `npm run typecheck` (frontend and tooling) | PASS |

Local verification: Linux x86_64, Git 2.56.1, Node 24.24.0, pinned TypeScript
5.9.3 with the matching lockfile. The native Zig toolchain is unavailable in
this verification session; hosted CI will validate formatting, native builds
and browser tests against the fixed revision.

### Follow-up: expired socket deadlines on Windows

Hosted run 50276799397 confirmed the LF fix (Windows reached native tests)
and the TypeScript fix (browser E2E passed). Native Windows testing exposed
another error: Zig 0.17.1's Windows Threaded backend returns
`ConcurrencyUnavailable` when timed network I/O is submitted, including an
already-expired timeout. Reject expired deadlines before calling the backend,
using the same absolute deadline for positive durations; preserve backend
errors rather than falling back to unbounded I/O. The existing immediate read
timeout test is unchanged; a new test exercises expired absolute read and
write deadlines.

The official Zig 0.17.1 Linux archive was then downloaded and checksum
verified. On Linux x86_64, `zig fmt --check src/runtime/socket.zig`,
`node scripts/architecture.ts` and
`zig test src/runtime/socket.zig -fno-llvm -fno-lld` passed (5/5 socket tests).
Positive timed network I/O on the Windows Threaded backend is still a
platform capability limitation; this change does not claim to implement it.

## Quality-gate batch — 2026-12-18

Platform: Windows x64, Zig 0.17.1, Node 22.23.5.

| Command | Result |
|---|---|
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |
| `zig build fmt` | PASS |
| `zig build test --summary all` | PASS: 56/56 tests |
| `zig build test -Doptimize=ReleaseSafe --summary all` | PASS: 60/60 tests |
| `zig build taxonomy-test --summary all` | PASS: 5 taxonomy suites |
| `zig build` | PASS: native demo |
| `node scripts/smoke.ts` | PASS: 7/7 localhost HTTP checks |
| `node benchmarks/http.ts --iterations 100 --concurrency 8 --warmup 20` | PASS: 2349.977 req/s; p50 2.436 ms; p95 2.952 ms; p99 3.364 ms |

The benchmark is a repeatable baseline on this host, not a production
performance guarantee or an enforced threshold. The deterministic fuzz suite
uses a fixed seed and bounded 256-byte inputs so it remains available in the
normal test command; a native fuzzing engine is still optional.

## Versioned HTTP mapping batch — 2026-12-18

Platform: Windows x64, Zig 0.17.1, Node 22.23.5.

| Command | Result |
|---|---|
| `zig build fmt` | PASS |
| `zig build test --summary all` | PASS: 66/66 tests |
| `node tools/codegen/check.ts` | PASS: deterministic output / no mapping drift |
| `node tools/codegen/http-mapping.ts --input examples/contracts/echo.http.json --output <artifact>` | PASS: deterministic generated Zig adapter |
| `zig build -Dwith-idl=true idl-check --summary all` | PASS: generated IDL + generated HTTP adapter + 1/1 real HTTP contract test |
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |
| `node scripts/progress.ts --json` | PASS: mapping feature and module evidence validated |

The Echo endpoint no longer owns a handwritten HTTP adapter in its contract
test; `mapping.route(native)` supplies the typed route generated from the
version-1 mapping document. The default `zig build` path still does not invoke
Node or Koko IDL.

## Contract field-validation batch â€” 2026-12-18

Mapping version 1 now declares required, optional and JSON-default request
fields. The generated Echo adapter normalizes defaults before typed parsing and
returns structured JSON errors for missing, unknown, invalid and malformed
input.

| Command | Result |
|---|---|
| `zig build fmt` | PASS |
| `zig build test --summary all` | PASS: 67/67 tests |
| `zig build -Dwith-idl=true idl-check --summary all` | PASS: generated Echo route, 1/1 contract test |
| `node tools/codegen/check.ts` | PASS: deterministic generator output |

The mapping layer owns HTTP validation and error codes; Koko IDL remains the
owner of WebIDL parsing and generated type semantics.

## Multi-operation mapping batch — 2026-12-18

The version-1 generator now preserves mapping order, emits one typed adapter per
operation and exposes `routes(.{ ... })` with compile-time handler signatures.
The Echo contract exercises both `/echo` and `/mirror`; single-operation
mappings retain the `route(native)` compatibility function.

| Command | Result |
|---|---|
| `zig build fmt` | PASS |
| `zig build test --summary all` | PASS: 67/67 tests |
| `zig build -Dwith-idl=true idl-check --summary all` | PASS: 2 generated operations, 1/1 contract test |
| `node tools/codegen/check.ts` | PASS: deterministic multi-operation output |
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |

## Contract and transport correctness follow-up

Linux x86_64, Zig 0.17.1, Node 24.24.0. Fixed typed path/query/body
merging, OpenAPI multi-method paths, bodyless client error handling,
response rejection/metrics, and rate limit Retry-After. Restored ledger
evidence for tracked minimal/taskboard source (not promoted to VERIFIED).

- zig build test --summary all: PASS, 106/106.
- zig build -Dwith-idl=true idl-check --summary all: PASS, 2/2 fixture tests (pinned IDL package cached from the exact git revision).
- node tools/codegen/check.ts, node tools/codegen/client-check.ts,
  node scripts/architecture.ts, node scripts/progress.ts: PASS.
- Native Windows/macOS and complete remote CI remain to be verified.

## Package-resolved CLI and generated client smoke

Linux x86_64, Zig 0.17.1, Node 24.24.0. The default scaffold pin now
uses the corrected framework tree at 2e1c9f477dc42ccd02bc074f29bf187f9801902e.
The exact package hash was computed with zig fetch against an archive
of that tree. Remote-mode testing used the hash-verified package cache
because Zig's direct Git transport was unavailable in this workspace.

- zig build fmt, zig build: PASS.
- zig build test --summary all: PASS, 106/106.
- zig build test -Doptimize=ReleaseSafe --summary all: PASS, 106/106.
- zig build -Dwith-idl=true idl-check --summary all: PASS, 2/2.
- node scripts/smoke.ts: PASS, 7/7 loopback HTTP checks.
- node scripts/cli-smoke.ts: PASS, minimal/API/fullstack local and fullstack
  remote package mode, generate/build/test; both fullstack projects invoke
  the generated SDK against a running native HTTP server.
- Node codegen, client compatibility, architecture and progress checks: PASS.
- Native Windows/macOS and clean remote fetching remain CI verification.
Full PostgreSQL/SDK CRUD and comparative production-load benchmarking remain
separate acceptance work; this batch does not claim those gates are complete.

## Pool recovery and database time budgets

Linux x86_64, Zig 0.17.1. Pool growth reserves a slot and dials outside
the pool mutex, lease admission observes cancellation and bounded timeout,
and optional idle-health checks retire disconnected handles without replay.
Postgres supports opt-in connection, statement and lock timeouts.

- zig build test --summary all: PASS, 108/108.
- zig build test -Doptimize=ReleaseSafe --summary all: PASS, 108/108.
- Pool tests cover overflow, cancellation on idle, fail-fast admission,
  lock-free dial reservation, busy shutdown and idle handle retirement.
- Driver option tests and live PostgreSQL proof are exercised by the
  application test gate in the subsequent integration batch.

## Contract-first PostgreSQL acceptance and performance sample

Linux x86_64, Zig 0.17.1, Node 24.24.0, PostgreSQL 17.12; disposable loopback
database, exact IDL pin cached from its upstream Git tree. The example routes
now use generated contextual IDL bindings rather than separate handwritten
wire models. The generated SDK uses typed item objects and item arrays.

- Debug and ReleaseSafe framework: PASS, 108/108 each.
- Optional Koko IDL fixture integration: PASS, 2/2.
- PostgreSQL app and driver tests: PASS, 7/7.
- Codegen/OpenAPI/SDK, formatter, architecture and progress validation: PASS.
- Real SDK CRUD: PASS (PATCH, numeric ID and name validation, malformed and
  spoofed JSON, structured 400/404, parallel creates, delete 204).
- Tagged backend termination: PASS; the API recovered via new leases.
- Process restart and migration idempotency: PASS, 2 migration rows and
  zero test item rows after cleanup.
- ReleaseFast loopback benchmark: 5 workloads, 1000 measured requests per
  workload per concurrency level; all successful. 100 warmup requests each.

| Workload | Concurrency 32 req/s | p95 ms | Concurrency 64 req/s | p95 ms |
|---|---:|---:|---:|---:|
| Plain | 1897 | 29.68 | 1764 | 63.52 |
| JSON | 4424 | 14.44 | 1661 | 283.38 |
| CPU | 3522 | 13.24 | 4172 | 16.80 |
| Bulk | 2122 | 17.99 | 5771 | 16.35 |
| PostgreSQL SELECT 1 | 2106 | 17.86 | 3121 | 26.25 |

This is a single shared cloud-host sample, not an SLA or a cross-framework
comparison. In particular the high JSON p95 at concurrency 64 indicates
load-tail work remains; measure on a dedicated host with multiple repeats.
The harness includes client, network loopback and server cost; do not compare
these numbers against other machines or keep-alive benchmarks without
matching the workload. Native Windows/macOS and the new real-PostgreSQL
CI job must be verified for the final commit.

## Feature-first completion: opaque credentials, assets and multipart forms

Linux x86_64, Zig 0.17.1, Node 24.24.0. This batch adds framework
functionality only; no throughput targets or optimization changes.

- Opaque credential provider tree: Debug and ReleaseSafe 111/111 each.
  Wire tests exercise bearer/session authorization, expired and revoked
  credentials, duplicate headers/cookies and missing/duplicate CSRF tokens.
- Combined feature tree: Debug and ReleaseSafe 120/120 each.
  Static asset wire tests cover GET/HEAD, conditional 304 and traversal
  rejection. Multipart tests cover binary payloads, boundaries, limits,
  duplicate headers and every truncated prefix of a valid form.
- Taskboard native build and test: PASS, 3/3. Real loopback smoke: PASS,
  23/23 plus restart reset, including CSS ETag revalidation and HEAD.
- Root build and loopback smoke: PASS, 7/7.
- Formatter, architecture, progress, codegen drift and client checks: PASS.
- Windows/macOS and optional dependency CI must still be observed for
  this revision. No new performance sample was collected.

These are opt-in process-local credentials (initial identity verification and
distributed sessions remain application-owned), an embedded manifest rather
than runtime file streaming, and bounded buffered multipart parsing rather
than streaming uploads. Native TLS, HTTP WebSocket upgrade and OS signal
wiring remain open.

## Production functionality batch: native lifecycle, WebSockets, downloads and recovery

Linux x86_64, Zig 0.17.1, Node 24.24.0, disposable PostgreSQL 17.12.
No throughput optimization or new SLA claim in this batch.

- Framework Debug and ReleaseSafe: PASS, 126/126 each on the combined tree.
- Drain: real socket active response finishes; deadline cancels cooperative
  handler and queued owners; actual SIGTERM process smoke returns exit 0
  after interrupting an idle keep-alive connection.
- Optional Koko WebSocket fixture: PASS, 2/2; real loopback TCP smoke
  rejects six invalid/unauthorized upgrades and verifies 101, masked ping,
  text echo and close with frames sent alongside the HTTP head. Fixed the
  generic auth challenge header lifetime found by this test.
- Borrowed regular-file response: verified 40,000-byte download, HEAD,
  single/suffix ranges and unsatisfiable range over HTTP wire.
- Root HTTP smoke 7/7; Taskboard native test 3/3 and real HTTP 23/23 plus
  restart reset; IDL fixtures 2/2. Codegen drift/client/format/architecture
  and progress checks PASS.
- PostgreSQL app/driver tests 7/7; generated SDK CRUD/concurrent/reconnect/
  restart PASS. Explicit migration twice and process-only mounted-secret
  mode; pg_dump -> fresh database -> generated SDK read/write PASS. Cleanup
  verified zero source fixture rows and zero leftover restore databases.
- Windows x64 and macOS arm64 cross-build of the signal-aware native demo
  passed during development; native runs must be observed in exact final CI.

Native TLS remains a deployment edge choice; a real public deployment
requires verified HTTPS, supervisor hard timeout for uncooperative code,
persistent identity if required, production backup/rotation/rollback drills,
security review and load evidence. No assertion of production readiness at
an untested deployment.

### Starter onboarding and listener follow-up

- Linux x86_64, Zig 0.17.1 and Node 24.24.0: clean project scaffold, build,
  tests and live HTTP passed for minimal, API, fullstack and fullstack with
  the pinned remote dependency resolved from a package cache. The minimal
  quickstart edit served /ready; the fullstack SDK called the native server.
- Framework Debug and ReleaseSafe: 126/126 each. Root HTTP smoke: 7/7.
  SIGTERM drain smoke and architecture/format checks passed.
- Windows x64 cross-build and test typecheck passed. Native Windows and
  macOS CLI onboarding are configured in CI, not verified locally.

### Production edge and socket deadlines

- Linux x86_64, Zig 0.17.1: 128/128 framework tests in Debug and ReleaseSafe,
  live HTTP 7/7 and SIGTERM drain passed. The joined guard was exercised
  directly; Windows x64 cross-build/typecheck is not a native runtime pass.
- Local Caddy 2.6.2 and 2.11.2 with HTTP/3-capable curl 8.14.1 negotiated
  HTTP/1.1, HTTP/2 and HTTP/3-only with trusted TLS, rejected the untrusted
  certificate, kept non-health routes private by default and exercised a
  two-upstream cutover/rollback. This was isolated loopback, not public DNS,
  a public certificate, target firewall, or a live service-manager drill.
- PostgreSQL 17.12: 8/8 app/driver tests, generated SDK CRUD/restart, release
  migration and fresh-database backup/restore passed. Before restore the
  empty database returned HTTP 503 without automatic schema creation.
  Test cleanup left zero fixture rows and zero restore databases.

### Optional OpenAPI explorer

- Linux x86_64, Zig 0.17.1: framework Debug and ReleaseSafe 130/130 each;
  PostgreSQL example and driver tests 9/9; governance and formatting PASS.
- PostgreSQL 17.12 and Chromium 156: a real browser loaded the local Swagger
  UI and sent GET /health to the native server. The served OpenAPI document
  matched the generated artifact byte-for-byte. The browser made no external
  requests, POST had no Try it out button, and docs routes returned 404 both
  by default and with a production opt-in attempt. The test database was
  left with zero rows. The pinned npm tooling audit reported zero advisories
  at test time; that is not an application security audit.

### PostgreSQL item access and write safeguards

- Linux x86_64, Zig 0.17.1: framework 131/131 Debug and ReleaseSafe;
  PostgreSQL app/driver 9/9. Format, architecture, OpenAPI/client drift and
  compatibility, loopback HTTP 7/7 and SIGTERM drain passed.
- PostgreSQL 17.12: unauthorized callers receive 401, another owner cannot
  read/update/delete a record, and older unowned data remains private.
  Independent native processes concurrently replayed one create receipt;
  restart, conflicting input, expiration, per-owner quota and Retry-After
  passed. The dedicated DB ended with no items, receipts or restore DBs.
- Swagger UI browser flow and PostgreSQL backup/restore also passed locally.
  Public exposure stays unchanged: the sample edge still allows only health.
  Verify identity provisioning, quota policy and retention jobs on staging.

### Isolated staged rollout and optimized startup

- The old optimized API build could fail at startup with DuplicateService.
  The service token fix passed the equal-layout identity regression and the
  actual ReleaseSafe API startup; the Linux ReleaseFast bounded PostgreSQL
  workload also ran successfully. No performance comparison is implied.
- On Linux with Zig 0.17.1, Caddy 2.6.2, HTTP/3-capable curl and PostgreSQL
  17.12 using SCRAM, the isolated release drill passed for two distinct
  ReleaseSafe artifacts. It checked least-privilege migration, liveness vs
  readiness, authenticated HTTP/3, overlapping bearer rotation, rollback
  without restoring the old bearer, and clean SIGTERM.
- The maintenance-only role purged an expired receipt without opening
  product data. Backup/restore into a fresh database preserved requests
  and replay state; restored data also accepted a new write. No drill
  databases, roles or mounted secrets remained.
- This is loopback evidence; no target firewall, live systemd host, public
  hostname, or production database was changed or verified.

### High-level OpenAPI explorer batch - 2026-12-19

The stable root helper `mountApiDocs(comptime options)` now mounts the existing bounded
`web.api_docs` handler at `/docs`, `/openapi.json` and its local browser asset
paths. The feature is explicitly opt-in; applications that do not call it do
not expose documentation routes. The completed checklist item was removed
from `docs/FRAMEWORK_CHECKLIST.md`; public API and architecture evidence were
updated with ADR-0036.

| Command | Result |
|---|---|
| `zig test src/root.zig --test-filter "stable root mounts opt-in OpenAPI explorer routes"` | PASS: 8 tests in the filtered root graph |
| `zig build test --summary all` | PASS: 136/138, with 2 explicit Windows skips |
| `zig build -Doptimize=ReleaseSafe test --summary all` | PASS: 136/138, with 2 explicit Windows skips |
| `zig build fmt`, `zig build`, IDL/WebSocket checks, codegen/client checks and `git diff --check` | PASS |
| `node scripts/architecture.ts` | BLOCKED only by pre-existing deleted Taskboard files; no new dependency violation |
| `node scripts/progress.ts` | BLOCKED only because pre-existing deleted `examples/taskboard/build.zig` is required as evidence |

### Official Performance Lab batch - 2026-12-22

`benchmarks/performance` now provides the documented native Zig adapter and
TypeScript runner. The runner records a fingerprint, binary hash, configuration,
full-body validation, resource samples, immutable raw files, CSV and generated
Markdown. Connection churn and keep-alive are explicit workload policies;
allocation counters and hardware counters remain `NOT_MEASURED` unless a host
instrument is attached. Third-party adapters are explicit `NOT_SUPPORTED`.

| Command / run | Result |
|---|---|
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |
| `zig build perf-test` | PASS: 4/4 TypeScript tests |
| `zig build perf-app -Doptimize=ReleaseFast` | PASS: native KokoW adapter built on Windows x64, Zig 0.17.1 |
| `zig build perf-quick` | PASS: run `2026-12-22T10-14-11-168Z_kokow_win32_3dedd44d`; 6/6 validated workloads, 0 errors; peak sampled RSS 3,846,144 bytes; later direct lifecycle rerun `2026-12-22T10-16-51-092Z_kokow_win32_97d7d9ed` also had all 6 ports released |
| `zig build perf-report` | PASS: generated report from the immutable quick run above |
| `zig build perf-compare` | PASS as a command; comparison status `INCONCLUSIVE` when repetitions are insufficient or Windows dispersion exceeds the configured noise tolerance; the gate aggregates median metrics per workload and retains every raw repetition |
| Standard targeted run | PASS: run `2026-12-22T10-07-55-854Z_kokow_win32_01365c7a`; 5 repetitions, each 30,000 ms measurement + 10,000 ms warm-up, plaintext 128 B/concurrency 1; 821.94–933.52 req/s, p95 0.219–0.255 ms, 0 errors |
| `jetzig` adapter probe | `NOT_SUPPORTED`: no pinned checkout/configuration; no metric generated |
| Process cleanup | PASS: no `kokow-perf-server` process/listener remained after runs |

| Verified baseline | PASS: `2026-12-22T10-29-18-184Z_kokow_win32_eba51097`, commit `7092443`, clean tree, 30 observations (six workloads × five repetitions), artifact copied under `benchmarks/performance/baselines/verified/` |

The standard evidence is intentionally targeted to one workload through the
documented override; it is not a claim that every standard matrix combination
has run. No verified baseline has been promoted yet. A baseline comparison with
insufficient repetitions is recorded as `INCONCLUSIVE`, never as PASS.

### Performance adapter pack batch - 2026-12-22

The previously empty third-party adapter directories now contain pinned
manifests and a shared machine-readable workload contract. http.zig and
Tokamak have standalone source/build packs; zzz and Zinc retain source packs
with exact host/toolchain blockers; Jetzig and Zap retain upstream pin and
blocker evidence without fabricated source or metrics. The runner now reads
the manifests and distinguishes `NOT_RUN`, `BLOCKED` and `NOT_SUPPORTED`.

| Check | Result |
|---|---|
| `zig build -Doptimize=ReleaseFast` in `adapters/httpz` | PASS: build on Windows x64 / Zig 0.17.1 |
| http.zig loopback smoke | PASS: plaintext, JSON, headers, routing, query, sized body, stream and echo |
| `zig build -Dtarget=x86_64-linux-gnu -Doptimize=ReleaseFast` in `adapters/tokamak` | PASS: cross-target compile; native Windows is blocked by upstream `sys/mman.h` dependency |
| `zig build -Doptimize=ReleaseSafe` in `adapters/zzz` | PASS: source compile; requested ReleaseFast remains blocked by Tardy |
| `zig build -Doptimize=Debug` in `adapters/zinc` | BLOCKED: upstream Windows IOCP/API compatibility gap |
| `node --experimental-strip-types --test benchmarks/performance/tests/*.test.ts` | PASS: 13/13 tests |

## Audit final verification checkpoint - 2026-12-22

The framework audit changes are verified locally on Windows x64 with Zig
0.17.1. The latest remote KokoW CI run identified the original double-decode
failure in `koko-app/sdk-smoke.ts`; that code path is fixed in this batch. The
local PostgreSQL SDK smoke could not be repeated to completion because the
developer PostgreSQL service timed out while creating a disposable database;
the native framework and Koko-app build/test gates remain independent and pass.

| Command | Result |
|---|---|
| `zig build fmt` | PASS |
| `zig build test --summary all` | PASS: 169/171, 2 explicit Windows skips |
| `zig build -Doptimize=ReleaseSafe test --summary all` | PASS: 169/171, 2 explicit Windows skips |
| `zig build`, taxonomy, IDL/WebSocket checks | PASS: 18/18 taxonomy; 2/2 IDL; WebSocket 5/5 steps |
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |
| `node tests/compile_fail/run.js` | PASS: 8 fixtures |
| `zig build cli; node scripts/cli-smoke.ts --local-only` | PASS: minimal/api/fullstack and dev recovery |
| `node scripts/smoke.ts` / `node scripts/websocket-smoke.ts` | PASS: HTTP 7/7; WebSocket rejection/upgrade cases pass |
| `node scripts/shutdown-smoke.ts` | SKIP: POSIX supervisor signal smoke is not applicable on Windows |
| `koko-app: zig build test; zig build -Doptimize=ReleaseSafe` | PASS: 11/11 and ReleaseSafe build |
| `node benchmarks/facade.ts` | BLOCKED locally by Windows loopback TCP `TIME_WAIT`/port exhaustion after repeated smoke runs; CI quality baseline passed |
| `zig build taxonomy-test --fuzz=10000` | BLOCKED by Zig 0.17.1: fuzz is not implemented on Windows |

## Runtime cancellation wakeup batch - 2026-12-22

`Socket.cancel` now shuts down both directions of the owned connection. This
is required for Zig 0.17.1's Windows threaded backend to wake a pending receive
before the worker is joined; the cancellation test previously timed out in the
full suite. The public HTTP form range alias was also added to keep the
copy-safe metadata contract explicit at the root facade. See ADR-0059.

### Query decoding and inline ownership audit - 2026-12-22

The Koko application no longer decodes list filters after the routing boundary
has already decoded query components. Query and form records now use ranges
into their own inline storage, so value copies remain valid; parser reuse
clears state on both success and failure. Regression coverage includes literal
plus, spaces, Unicode, percent, encoded delimiters, repeated keys, empty
values, malformed escapes, byte/field limits, filter/sort/pagination and the
KokoB-backed generated SDK smoke.

| Command | Result |
|---|---|
| `zig test src/routing/path.zig` | PASS: 5/5 |
| `zig test src/http/form.zig` | PASS: 7/7 |
| `zig build test --summary all` | PASS: 166/168, with 2 explicit Windows pipe-disconnect skips |
| `koko-app: zig build generate; zig build test --summary all` | PASS: 13/13 |
| `koko-app: zig build -Doptimize=ReleaseSafe` | PASS |
| `node koko-app/sdk-smoke.ts` | PASS: generated SDK CRUD, Unicode/filter pagination, auth, restart and KokoB audit inspection |

### Template scope and stream lifecycle regression batch - 2026-12-22

Nested templates now resolve unshadowed root model fields from lexical depth
zero, while nearest loop bindings continue to shadow them. The scanner search
uses `std.mem.indexOfPos`; compile-fail diagnostics and stream ownership tests
cover the corrected boundary.

| Command | Result |
|---|---|
| `zig build test --summary all` | PASS: 169/171, with 2 explicit Windows pipe-disconnect skips |
| `node tests/compile_fail/run.js` | PASS: 8 compile-fail fixtures |
| `zig test tests/integration/http_server.zig` via root build | PASS: 17/17 integration tests |
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |

### Koko-app KokoB primary-storage batch - 2026-12-20

`koko-app` now uses one KokoB lifecycle for KokoWatch observations, health
readiness and reference item CRUD. Item revisions retain action and actor
metadata, the audit-prune command is an explicit non-destructive retention
inspection, and the old app-local PostgreSQL client, SQL migrations and seed
files were removed. PostgreSQL remains available to the framework and
`examples/koko-api`, but is not linked by `koko-app`.

| Command | Result |
|---|---|
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |
| `zig build generate` in `koko-app` | PASS |
| `zig build test -Doptimize=Debug` in `koko-app` | PASS |
| `zig build test -Doptimize=ReleaseSafe` in `koko-app` | PASS |
| `zig build -Doptimize=ReleaseSafe` in `koko-app` | PASS |
| `node koko-app/sdk-smoke.ts` | PASS: CRUD, pagination, auth, validation, HEAD/204, restart and KokoB audit inspection |
| `git diff --check` | PASS |

Evidence is Windows x64 with Zig 0.17.1. Docker, Linux/macOS native runs,
production backup/restore and target SLA measurements remain unverified.

### KokoWatch foundation and temporal API - 2026-12-20

KokoWatch now links the pinned KokoB store into `koko-app`, owns its lifecycle,
and persists shop, product and price records as bounded temporal revisions.
Shopee URL normalization is explicit and live collection remains blocked until
permission and a compliant source integration exist. The combined OpenAPI
artifact includes the current health/items and KokoWatch mappings.

| Command | Result |
|---|---|
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |
| `zig build generate` in `koko-app` | PASS |
| `zig build test --summary all` in `koko-app` | PASS: 13/13 on Windows x64, Zig 0.17.1 |
| `zig build test -Doptimize=ReleaseSafe --summary all` in `koko-app` | PASS: 13/13 on Windows x64, Zig 0.17.1 |
| ReleaseSafe HTTP smoke | PASS: shop/product/price/history 201/201/201/200; KokoB-backed |

Docker execution, Linux/macOS native runs, live Shopee access, production
backup/restore and target SLA benchmarks remain unverified or blocked as
described in `koko-app/docs/PROGRESS.md`.

### KokoWatch mock load and KokoB pagination - 2026-12-20

The local fixture generator now creates 100 shops, 100 products and 9,000
dated price observations over 90 days. The bounded loader completed 9,200 HTTP
mutations in 79.82 seconds at 115.3 requests/second on Windows x64 with Zig
0.17.1 and Node 22. After a process restart, the backend returned all 100
shops, all 100 products and 90 history records for one product. KokoB access is
serialized at the adapter boundary and list/history queries paginate across
KokoB's 1,024-object page size.

### Separate Next.js frontend - 2026-12-20

The KokoWatch UI is now isolated in `frontend/` as a normal Next.js
application. It syncs the backend-generated TypeScript client, calls the
backend through a server-only proxy, and renders real shop/product/price data
without exposing `KOKOW_API_BEARER` to browser code.

| Command | Result |
|---|---|
| `npm run typecheck` in `frontend` | PASS with Next.js 16.5.3 |
| `npm audit --omit=dev` in `frontend` | PASS: 0 vulnerabilities |
| `npm run build` in `frontend` | PASS: standalone Next.js production build |
| Next.js production + KokoW HTTP smoke | PASS: frontend `/` 200 and `/api/kokow/health` proxy 200 |

Docker image execution and browser E2E are not run in this workspace because
Docker/browser CI is not available.

### CI failure diagnosis and workflow hardening - 2026-12-20

GitHub Actions run `50580491364` for `fced59c` was inspected before changing
the workflow. Framework, contracts, PostgreSQL/CRUD, edge-release and
architecture jobs passed. The two failures were infrastructure/toolchain
boundaries, not framework test failures:

- The Linux quality job ran Zig 0.17.1 fuzzing in Debug and failed with
  `corrupted coverage file ... pcs_len was zero`. The campaign now runs in
  `ReleaseSafe`, which keeps safety checks enabled and avoids the known Debug
  coverage-table failure.
- The containerized staged-rollout job failed at `git worktree add` with
  `dubious ownership` because the checkout is mounted from the host. The job
  now registers `$GITHUB_WORKSPACE` as a safe directory inside the container
  before creating the detached worktree.

| Command | Result |
|---|---|
| `node scripts/architecture.ts`, `node scripts/progress.ts` | PASS: architecture 0 errors and 0 warnings |
| `zig build fmt` | PASS: Windows x64, Zig 0.17.1 |
| `zig build test --summary all` | PASS: 147/149, with 2 explicit Windows deadline skips |
| `zig build -Doptimize=ReleaseSafe test --summary all` | PASS: 147/149, with 2 explicit Windows deadline skips |
| `zig build -Doptimize=ReleaseFast test --summary all` | PASS: 147/149, with 2 explicit Windows deadline skips |
| `zig build taxonomy-test --summary all` and ReleaseSafe equivalent | PASS: deterministic taxonomy suite |
| `zig build taxonomy-test --fuzz=10K -Doptimize=ReleaseSafe` | BLOCKED locally: Windows Zig reports fuzz mode is not implemented; Linux CI rerun is required |
| `node tools/codegen/check.ts` and `git diff --check` | PASS |

### CI rerun after workflow hardening - 2026-12-20

GitHub Actions run `50581949920` for commit `b5bd3056f8fa98474907e0dcc24fd55bc2ee9d33`
completed successfully. Native verification is now observed separately on all
three hosted platforms; this is not a cross-build claim.

| Job | Actual result |
|---|---|
| `framework (ubuntu-latest)` | PASS: CLI onboarding, Debug, ReleaseSafe, loopback, shutdown and progress |
| `framework (macos-latest)` | PASS: CLI onboarding, Debug, ReleaseSafe, loopback, shutdown and progress |
| `framework (windows-latest)` | PASS: CLI onboarding, Debug, ReleaseSafe, loopback, shutdown and progress; two backend-dependent deadline tests remain explicit skips |
| `quality` | PASS: ReleaseSafe coverage-guided fuzz 10K, npm audit and four-repeat facade benchmark artifact |
| `contracts` | PASS: codegen drift/client, IDL, WebSocket adapter and native WebSocket smoke |
| `postgres-crud` | PASS: PostgreSQL CRUD/recovery, production-layout app, Docker image, browser Swagger smoke and ReleaseFast benchmark |
| `edge-release` | PASS: TLS/HTTP3 and upstream cutover/rollback smoke |
| `staged-rollout` | PASS: previous/candidate builds, least-privilege migration, credential rotation, rollback and SIGTERM drill |
| `architecture-governance` | PASS: 0 errors and 0 warnings |

The remaining release blockers are target-specific production decisions and
the Zig/Windows backend limitation for positive timed network I/O. Performance
budgets still require a declared workload and target host.

### Backlog implementation and verification — 2026-12-20

Windows x64, Zig 0.17.1 and Node 22.23.5. Local and origin/main started at
`b3ba87e`. That revision had already removed the static minimal and Taskboard
packages. The present batch retired the two orphan Taskboard files and pointed
current governance and CI evidence to clean scaffolds and PostgreSQL examples.
Taskboard results earlier in this ledger are historical.

The native CLI supervises a POSIX process group or Windows Job Object, regenerates
contract artifacts and recovers from broken edits. The repository production
layout runs generated versioned CRUD, PostgreSQL migrations and development
seed with an operator bearer. It implements bounded collection queries,
transactional mutation audit and bounded operator-triggered retention.
The framework also gains precompressed public assets, bounded atomic uploads
and opt-in WebSocket heartbeat on polling transports. ADR-0041 through ADR-0044
record process, application, web and transport ownership.

| Check | Actual result |
|---|---|
| `node scripts/architecture.ts`, `node scripts/progress.ts` | PASS, architecture 0 errors and 0 warnings |
| `zig build fmt`, `git diff --check` | PASS |
| `zig build test --summary all`, ReleaseSafe equivalent | PASS, 147/149 each with two existing Windows deadline skips. Debug socket cancellation reports existing PIPE_DISCONNECTED diagnostics |
| `zig build`, `node scripts/cli-smoke.ts --local-only` | PASS, all three templates, source and mapping reload, invalid Zig and IDL recovery, matching generated OpenAPI/client and port release |
| `zig build -Dwith-idl=true idl-check`, `node tools/codegen/check.ts`, `node tools/codegen/client-check.ts` | PASS, 2/2 IDL fixture tests and drift/client compatibility |
| `zig build -Dwith-websocket=true websocket-check`, `node scripts/websocket-smoke.ts` | PASS, 3/3 adapter tests and native loopback upgrade/frame checks |
| `node scripts/smoke.ts`, `node scripts/shutdown-smoke.ts` | HTTP 7/7. POSIX supervisor smoke explicitly skipped on Windows |
| `koko-app: zig build generate`, Debug and ReleaseSafe app tests, ReleaseSafe build | PASS, 7/7 in each app test mode |
| `node koko-app/sdk-smoke.ts` on an isolated PostgreSQL 15 TCP instance | PASS, auth/CRUD, bounded queries, invalid JSON, HEAD/204, restart and retention. Four migration rows, zero remaining items, one seed record, and one expired audit event purged |
| `examples/koko-api: zig build -Doptimize=ReleaseSafe test` and build | PASS, 11/11 app/driver tests |
| `npm audit --audit-level=high --prefix examples/koko-api` | PASS, npm reported zero advisories for the pinned browser tooling |
| `zig build taxonomy-test --fuzz=10K` | Windows Zig reports unsupported. Linux campaign configured in CI |
| `zig build -Dtarget=x86_64-linux-gnu cli`, `zig build -Dtarget=aarch64-macos cli` | Cross-builds passed. WSL's Linux image is missing and native Linux/macOS verification remains open |

`zig build facade-bench -Doptimize=ReleaseFast` and
`node benchmarks/facade.ts --iterations 250 --warmup 32 --concurrency 16 --repeats 4`
passed on the same Windows host. The 256-byte loopback workload succeeded for
every measured request, each 1025-byte probe returned 413, and the delayed
endpoint hit the intentional client timeout. Observed throughput ranges were
2367–3120 req/s for high-level and 2500–2856 req/s for low-level. The raw
local report is `.zig-cache/facade-benchmark-final.json`. CI can save its
own raw artifact. Performance budgets for a target deployment remain open.

Docker is unavailable locally. Hosted native CI, Docker, public TLS,
target backup/rotation/rollback, the browser release gate and product
retention/reconnect policies are still open.

### Product-serving hardening batch - 2026-12-20

Implemented and verified on Windows x64 with Zig 0.17.1:

- `DatabaseSetup.migrate_on_start` keeps the existing development default while
  allowing release-owned migrations without a second database implementation.
- `koko-app migrate` and `KOKOW_MIGRATE_ONLY=1` apply the ordered PostgreSQL
  migrations and close the pool before exiting.
- Production `koko-app` settings default to no automatic migration and fail fast
  when the serving process lacks a database URL or bearer credential.
- The application image has production-safe environment defaults and a curl
  healthcheck; Compose has an API healthcheck and retains development overrides.

Verification status for this batch: `zig build fmt` PASS; framework Debug and
ReleaseSafe tests PASS (7/7 build steps each); `koko-app zig build generate`
PASS; `koko-app` Debug and ReleaseSafe tests PASS (8/8 each); ReleaseSafe app
build PASS; `node scripts/architecture.ts` PASS (0 errors, 0 warnings);
`node scripts/progress.ts` PASS; both codegen drift/client checks PASS; and
`git diff --check` PASS. Docker is still unavailable on this workstation, so
the image/Compose healthcheck remains unverified locally and must be run in a
Docker-capable environment or CI.

### Observability test taxonomy batch - 2026-12-20

The structured observability tests now live in `tests/unit/observability.zig`
and run through the repository taxonomy against the public `kokow` API. The
implementation module keeps only production code; runtime behavior and public
ownership are unchanged.

| Command | Result |
|---|---|
| `zig build fmt` | PASS: Zig 0.17.1 |
| `zig build taxonomy-test --summary all` | PASS: 15/15 on Windows x64 |
| `zig build -Doptimize=ReleaseSafe taxonomy-test --summary all` | PASS: 15/15 on Windows x64 |
| `zig build test --summary all` | PASS: 2 explicit Windows skips; taxonomy step included and cached in this run |
| `zig build -Doptimize=ReleaseSafe test --summary all` | PASS: 2 explicit Windows skips; taxonomy step included and cached in this run |
| `zig build cli` | PASS on Windows x64, Zig 0.17.1 |
| `git diff --check` and matrix JSON parse | PASS |
| `node scripts/architecture.ts` | BLOCKED only by pre-existing deleted Taskboard files; no new dependency violation |

### High-level database and health DX batch - 2026-12-19

The stable root now exposes `installDatabase`/`DatabaseSetup` and
`mountHealthProbes`. Database installation reuses the canonical typed service
and lifecycle hooks, then runs ordered migrations and an optional seed callback
before serving. Health probes reuse the runtime-owned state and register
explicit `/live` and `/ready` routes; nothing is exposed implicitly.

| Command | Result |
|---|---|
| `zig test src/root.zig --test-filter "stable root installs database lifecycle"` | PASS: 8 tests in the filtered root graph |
| `zig test src/root.zig --test-filter "stable root mounts health probes"` | PASS: 8 tests in the filtered root graph |
| `zig build fmt` | PASS |
| `zig build test --summary all` | PASS: 138/140, with 2 explicit Windows skips |
| `zig build -Doptimize=ReleaseSafe test --summary all` | PASS: 138/140, with 2 explicit Windows skips |
| `zig build`, IDL/WebSocket checks, codegen/client checks | PASS |
| `node scripts/architecture.ts` | BLOCKED only by pre-existing deleted Taskboard files; no new dependency violation |
| `git diff --check` and `MODULE_MATRIX.json` parse | PASS |

### Checklist audit - 2026-12-19

The framework checklist was reconciled with the existing implementation and
evidence. Contract-first DTO/validation/native adapter/OpenAPI/TypeScript
generation, generated-client CRUD coverage and the stable error envelope were
already implemented; those lines were removed from
`docs/FRAMEWORK_CHECKLIST.md`. The completed `[x]` entries were also removed
from the older `docs/PRODUCTION_CHECKLIST.md` and `docs/ROADMAP.md`; those files
now contain only remaining work. Historical evidence remains in the feature
matrix, prior progress entries and ADRs.

### High-level metrics endpoint batch - 2026-12-19

`Application.withObservability` and `Application.withMetrics` now forward the
existing observability contract into `Application.run`. The stable root helper
`mountMetricsEndpoint` registers an explicit bounded Prometheus-compatible
`/metrics` endpoint over the canonical atomic counters. At that point in the
ledger, structured log and trace exporters were still open; the later
structured-writer batch below closes the bounded JSON-line part of that work.

| Command | Result |
|---|---|
| `zig test src/root.zig --test-filter "stable root mounts metrics endpoint"` | PASS: 8 tests in the filtered root graph |
| `zig build fmt` | PASS |
| `zig build test --summary all` | PASS: 139/141, with 2 explicit Windows skips |
| `zig build -Doptimize=ReleaseSafe test --summary all` | PASS: 139/141, with 2 explicit Windows skips |
| `zig build`, IDL/WebSocket checks, codegen/client checks | PASS |
| `node scripts/architecture.ts` | BLOCKED only by pre-existing deleted Taskboard files; no new dependency violation |
| `git diff --check` and `MODULE_MATRIX.json` parse | PASS |

### CLI dev cleanup batch - 2026-12-19

`kokow dev` now cleans up its active `zig build run` child when the watcher
exits or encounters an error, and reports child-start/source-scan failures with
the failing boundary. The command remains a bounded polling watcher; complete
native Windows/Linux/macOS verification and child-exit monitoring remain on
the checklist.

| Command | Result |
|---|---|
| `zig fmt tools/cli/src/main.zig` | PASS |
| `zig build cli` | PASS on Windows x64, Zig 0.17.1 |
| `node scripts/architecture.ts` | BLOCKED only by pre-existing deleted Taskboard files; no new dependency violation |
| `git diff --check` | PASS |

### Continuation checkpoint reconciliation - 2026-12-19

`docs/CONTINUE.md` now keeps only open work. Completed metrics, health,
database, OpenAPI and CLI cleanup items were removed from its action list;
their implementation evidence remains in this ledger and the related ADRs.

| Command | Result |
|---|---|
| `zig build fmt` | PASS |
| `zig build test --summary all` | PASS: cached Debug suite on Windows x64, Zig 0.17.1 |
| `zig build -Doptimize=ReleaseSafe test --summary all` | PASS: cached ReleaseSafe suite on Windows x64, Zig 0.17.1 |
| `zig build cli` | PASS on Windows x64, Zig 0.17.1 |
| `git diff --check` | PASS |
| `docs/architecture/MODULE_MATRIX.json` and `docs/FEATURE_MATRIX.json` parse | PASS |
| `node scripts/architecture.ts` | BLOCKED only by pre-existing deleted Taskboard files; no new dependency violation |

### Structured observability writer batch - 2026-12-19

Observability hooks now optionally emit redacted request records as bounded
JSON lines through a borrowed application-owned writer. Escaping is centralized
in the framework; query strings, headers and bodies are excluded, and an
oversized line is dropped without failing the request. The destination and its
lifecycle remain outside core. See ADR-0040.

| Command | Result |
|---|---|
| `zig fmt src/observability/events.zig src/observability/structured.zig src/observability/root.zig src/root.zig` | PASS |
| `zig test src/observability/structured.zig` | PASS: 7/7 on Windows x64, Zig 0.17.1 |
| `zig build test --summary all` | PASS: 139/141, with 2 explicit Windows skips, on Windows x64, Zig 0.17.1 |
| `zig build -Doptimize=ReleaseSafe test --summary all` | PASS: 139/141, with 2 explicit Windows skips, on Windows x64, Zig 0.17.1 |
| `zig build cli` | PASS on Windows x64, Zig 0.17.1 |
| `git diff --check` | PASS |
| `docs/architecture/MODULE_MATRIX.json` and `docs/FEATURE_MATRIX.json` parse | PASS |
| `node scripts/architecture.ts` | BLOCKED only by pre-existing deleted Taskboard files; no new dependency violation |
| `node scripts/progress.ts` | BLOCKED only because pre-existing deleted `examples/taskboard/build.zig` is required as evidence |

### Windows socket deadline defect and fix - 2026-12-23

Before the fix, expired or canceled reads stayed pending on Windows until the
peer closed. Both socket deadline tests hung when their Windows skip was
removed, and the demo server stopped answering after 200 half-open silent
peers. Fixed in `src/runtime/socket_windows.zig` (ADR-0067).

| Command / probe (Windows 10 x64, Zig 0.17.1) | Result |
|---|---|
| `zig build test --summary all`, Debug and ReleaseSafe | PASS: 183/183 tests (Debug), no Windows socket skips |
| demo server, 200 and 1,000 half-open silent peers, then `/health` after 15 s | PASS: 200 response (was: no response) |
| `node scripts/smoke.ts`, `node scripts/websocket-smoke.ts`, `websocket-check` | PASS |
| `node scripts/architecture.ts`, `zig build fmt` | PASS |
| `zig build` for `x86_64-linux-gnu` and `aarch64-macos` | PASS: cross-build only, not executed |
| `node scripts/shutdown-smoke.ts` | SKIP on Windows (POSIX signals) |

### Developer experience, tests and release files - 2026-12-23

| Command / probe (Windows 10 x64, Zig 0.17.1, Node 22.23.5) | Result |
|---|---|
| `zig build test`, `zig build compile-fail`, `zig build fmt` | PASS: 8/8 compile-fail fixtures |
| `node scripts/architecture.ts`, `node scripts/smoke.ts` | PASS |
| `node scripts/cli-smoke.ts` (local framework path) | PASS: three templates and explained CLI mistakes |
| `zig build` for `x86_64-linux-gnu` and `aarch64-macos` | PASS: cross-build only |
| stress profile, concurrency 50, 1 repeat, 128-byte payload | PASS: zero errors and timeouts |
| keep-alive load, 128 connections, before and after ADR-0067 (ad hoc Node client) | 7,755 to 11,465 requests/s; server CPU 98 s to 3.2 s |
| second server on a port already in use | FAIL: binds without error; `doctor` reports the port free |

`release.yml`, `update-pin.ts` and the `frontend` CI job have not been run.

### Performance evidence rerun after latest push - 2026-12-23

The Performance Lab was rerun after the repository advanced to `cb16e22`.
The standard matrix was split into three complete tracked phases so each result
could be reviewed and pushed independently: HTTP core 35/35 PASS, routing and
rendering 60/60 with five retained timeouts, and streaming 15/15 PASS. The
phase reports and aggregate totals are in
`docs/PERFORMANCE_BENCHMARK_2026-12-23.md`.

The official endurance profile produced 6/6 observations and two retained
streaming timeouts at concurrency 50. A stress matrix smoke covered every
configured concurrency, payload and variant with shortened 1-second scenarios;
it produced 204/210 observations and retained high-concurrency reset/deadline
failures. Quick correctness remained 21/21 with zero failures. A new
three-repetition KokoW/http.zig comparison passed on the same host/config.

### Port sharing defect fixed - 2026-12-23

| Command / probe (Zig 0.17.1) | Result |
|---|---|
| Windows 10: `zig build test --summary all` | PASS: 188/188 |
| Windows 10: second server on a busy port; `doctor` with a server on 8080 | PASS: `AddressInUse`; port reported unavailable |
| Windows 10: ten immediate restarts after killing a server with 20 live clients | PASS: 10/10 started |
| Linux (static musl build, Alpine under WSL2): unit, integration, CLI, taxonomy, smoke, SIGTERM drain, busy port, restart | PASS |
| `zig build` for `aarch64-macos` and `x86_64-macos` | PASS: cross-build only |

## Koko-IDL upgrade with UTF-8 strings (2026-12-23)

Moved every build to Koko-IDL `72afa73` with `generate --utf8-strings`
(ADR-0070). Windows 10, Zig 0.17.1, Node 22.23.5: `node scripts/architecture.ts`,
`zig build fmt`, `zig build test`, `zig build -Dwith-idl=true idl-check` (2/2),
`zig build compile-fail`, `zig build` and `zig build test` in `koko-app` and
`examples/koko-api` passed. `node scripts/cli-smoke.ts` passed for all three
templates with no `failed command` line. An earlier run stopped on a loopback
connect timeout; a plain Node server on this host showed the same (1 of 20
connects). Linux and macOS were not run.

### Core stabilization: cross-platform evidence validation - 2026-12-23

Fixed Performance Lab evidence validation so checksum paths use canonical
forward-slash names and a resolved run-directory boundary on every host. The
validator now rejects traversal, duplicate checksum entries, changed bytes,
missing checksum coverage and unlisted artifacts. Historical PASS reports no
longer depend on the absolute binary path from the machine that created them;
an optional binary copy inside the run directory is still verified when one is
present, while the captured binary SHA remains the measurement-time identity.

| Command | Result |
|---|---|
| `node --experimental-strip-types --test benchmarks/performance/tests/evidence.test.ts` | PASS: 2/2 regression tests |
| `zig build perf-test` | PASS: 19/19 Performance Lab tests |
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |
| `git diff --check` | PASS |

### Post-push quick benchmark on core stabilization - 2026-12-23

The complete quick workload contract was rerun on the pushed runtime commit.
All 21 observations and 144,489 requests were successful, and the evidence
bundle validated with checksums. The workload run is PASS; regression baseline
comparison remains INCONCLUSIVE because no verified baseline was supplied.

| Command / artifact | Result |
|---|---|
| `zig build perf-quick` | PASS workload: 21/21 observations, 144,489/144,489 successful, 0 failed |
| tracked report | [`docs/PERFORMANCE_BENCHMARK_2026-12-23.md`](PERFORMANCE_BENCHMARK_2026-12-23.md) |
| raw run directory | `benchmarks/performance/results/2026-12-23T05-25-10-675Z_kokow_win32_7cac853d` |
| evidence validation | PASS: 0 errors, checksums verified |
| baseline comparison | INCONCLUSIVE: no verified baseline supplied |
| cleanup | PASS: no `kokow-perf-server` process remained |

### Core stabilization: bounded handler-slot waits - 2026-12-23

The runtime no longer waits on a full handler semaphore with an uncancelable
wait. Each wait polls a short bounded interval and re-checks the request token
and absolute request deadline; a raced permit is returned when cancellation or
expiry wins. This keeps handler concurrency unchanged while preventing a full
pool from holding expired requests or shutdown tasks indefinitely.

| Command | Result |
|---|---|
| `zig build test --summary all` | PASS: 196/196 on Windows x64, Zig 0.17.1 |
| `zig build -Doptimize=ReleaseSafe test --summary all` | PASS: 196/196 on Windows x64, Zig 0.17.1 |
| handler-slot deadline regression | PASS: request expires while all permits are occupied |
| handler-slot cancellation regression | PASS: cancellation is observed while all permits are occupied |
| `git diff --check` | PASS |

### Core stabilization: terminal I/O deadlines - 2026-12-23

Submitted read/write timeouts now retire the socket on both POSIX and Windows.
This prevents a later response from reusing a stream after a partial write or
ambiguous read; a timeout discovered before submitting I/O remains a normal
deadline failure. The rule and rollback impact are recorded in ADR-0071.

| Command | Result |
|---|---|
| `zig test src/runtime/socket.zig --test-filter socket` | PASS: 12/12 on Windows x64, Zig 0.17.1 |
| timeout reuse regression | PASS: a timed-out read rejects subsequent writes on the active backend |
| pending cancellation / concurrent close regressions | PASS: read and write cancellation plus two racing close callers complete safely |

### Core stabilization: listener and streaming cleanup coverage - 2026-12-23

The existing exclusive listener implementation was retained and tested across
IPv4 wildcard, IPv6 loopback, port-zero allocation, busy-port refusal and
TIME_WAIT restart. Runtime response cleanup also now has a regression for a
valid streaming response whose callback fails during serialization; its owner
is released exactly once.

| Command / regression | Result |
|---|---|
| `zig test src/runtime/listener.zig` | PASS: 4/4 on Windows x64, Zig 0.17.1 |
| streaming callback failure ownership regression | PASS: response owner released once |
| `zig build test --summary all` | PASS: 196/196 on Windows x64, Zig 0.17.1 |
| `zig build -Doptimize=ReleaseSafe test --summary all` | PASS: 196/196 on Windows x64, Zig 0.17.1 |
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |

### CI generated-contract drift fix - 2026-12-23

Investigated workflow run `51259184011`. The `postgres-crud` job passed
generation, compilation and 13/13 application tests, then failed only because
`git diff --exit-code -- koko-app/generated` detected two stale contract files.
The pinned compiler-generated output adds the canonical
`__koko_idl_BigInt` helper to `health.contract.zig` and `watch.contract.zig`.
The files were regenerated; no generated code was hand-edited.

| Check | Result |
|---|---|
| Koko-IDL remote pin | `7c399db14b21a8d2453f98cf5666854e29107370`, exact Zig package hash recorded in all consumers |
| `zig build generate` in `koko-app` | PASS; generated BigInt declarations present |
| two consecutive generation hashes | PASS; contracts, mappings, OpenAPI and SDK outputs identical |
| `node tools/codegen/check.ts` | PASS: deterministic HTTP/OpenAPI/TypeScript output |
| `node tools/codegen/client-check.ts` | PASS |
| `zig build -Dwith-idl=true idl-check --summary all` | PASS: 2/2 |
| `koko-app: zig build generate test --summary all` | PASS: 13/13 |
| `examples/koko-api: zig build generate test --summary all` | PASS: 11/11 |

The CI generated-diff assertion remains enabled. The dependency decision and
rollback rule are recorded in ADR-0072.

### Runtime body-limit overflow guard - 2026-12-23

Configuration now rejects `usize.max` as a body limit because the bounded
chunked reader needs one sentinel byte (`max_body_bytes + 1`) to detect an
oversized body. This closes an integer-overflow path before allocation while
leaving the normal body fast path unchanged. Regression coverage exists in
`src/core/config.zig` and `src/runtime/server.zig`.

| Check | Result |
|---|---|
| `zig test src/core/config.zig` | PASS: 2/2 |
| `zig build test --summary all` | PASS after integration |
| `zig build -Doptimize=ReleaseSafe test --summary all` | PASS after integration |

### Connection-capacity follow-up - 2026-12-23

The c=256 failure was isolated by payload and warm-up. c=256 with 128-byte
payload passed 3/3 with zero failures. c=256 with 1 MiB payload failed only on
the first repeat under a 2-second warm-up (48 connect timeouts), then passed
the remaining repeats; the same 1 MiB scenario passed with a 10-second
warm-up. The original five-payload matrix remains recorded as FAIL, while the
follow-up indicates a large-response warm-up boundary rather than a general
small-connection admission failure. See
[`docs/PERFORMANCE_CONNECTION_THREADS_2026-12-23.md`](PERFORMANCE_CONNECTION_THREADS_2026-12-23.md).

### P1 connection/thread capacity evidence - 2026-12-23

Added a focused, reproducible Performance Lab matrix at concurrency 1, 32,
128 and 256 using the stress profile. The c=1, c=32 and c=128 invocations
passed with zero request failures. The c=256 invocation is correctly retained
as `FAIL`: one of five observations had 45 failed requests (45,886 attempted,
45,841 successful). All observations reached their requested concurrency and
reported zero queue waiting time. The full table and raw run directories are
in [`docs/PERFORMANCE_CONNECTION_THREADS_2026-12-23.md`](PERFORMANCE_CONNECTION_THREADS_2026-12-23.md).

A separate Windows process probe measured 131 threads both idle and with 128
silent TCP clients; private bytes rose from 37,494,784 to 40,660,992 and the
working set from 5,226,496 to 10,031,104. Context-switch counters returned
blank/zero from the selected Windows provider and remain `NOT_MEASURED`.
The default connection-thread budget was not changed. Baseline comparison is
`INCONCLUSIVE` because no verified baseline was supplied.

### Final post-change verification - 2026-12-23

| Command | Result |
|---|---|
| `zig build fmt` | PASS |
| `zig build perf-micro` | PASS: 100,000 iterations, 2,693.952 ns/op, 371,201.863 ops/s |
| `zig build compile-fail` | PASS: 8/8 templates |
| `zig build perf-test` | PASS: 19/19 tests |
| `zig build -Dwith-idl=true idl-check --summary all` | PASS: 2/2 generated contract tests |
| `zig build -Dwith-websocket=true websocket-check --summary all` | PASS: 5/5 build steps |
| `node scripts/websocket-smoke.ts` | PASS: rejected upgrades plus real TCP 101/frame handoff |
| `node scripts/shutdown-smoke.ts` | SKIP: POSIX supervisor signal smoke is not applicable on Windows |
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |
| `node scripts/smoke.ts` | PASS: 7/7 |
| `node scripts/cli-smoke.ts` | PASS: minimal, api and fullstack templates; recovery/cleanup passed |
| `zig build perf-quick` | PASS workload: 21/21 observations, 142,398/142,398 successful, 0 failed; baseline `INCONCLUSIVE` |

The latest quick run and its checksum result are indexed in
[`docs/PERFORMANCE_BENCHMARK_2026-12-23.md`](PERFORMANCE_BENCHMARK_2026-12-23.md).

### koko-webv2 integration pin - 2026-12-23

Updated and pushed `koko-webv2` commit `7c46cb0` with its
`vendor/kokow` gitlink pinned to KokoW `b0bae9a`. The webv2 application passed
both Debug and ReleaseSafe `zig build test` gates (5/5 each). Its browser smoke
was attempted and is `BLOCKED` on this host because `google-chrome` is not
installed; no browser PASS is claimed.

The pin update includes the Koko-IDL lockfile synchronization and generated
contract drift and listener-admission fixes from KokoW `b0bae9a`; the webv2 Debug and ReleaseSafe gates
were rerun after updating the gitlink and passed 5/5 each.

### Runtime admission backlog fix - 2026-12-23

Baseline KokoW `36caf49` was rerun with the exact c=256 focused command. It
reproduced 51 `connect ETIMEDOUT` failures in repeat 3. Source inspection and
the measured before/after result identified the fixed listener backlog of 128
as smaller than the existing 128 connection threads plus 256 queue entries.
ADR-0073 records the decision; KokoW `0ab112b` derives a saturating backlog
from those existing budgets without changing thread count, handler slots,
queue capacity, buffer ownership or timeout semantics.

| Check | Result |
|---|---|
| `zig test src/runtime/listener.zig` | PASS: 5/5 |
| `zig test src/runtime/socket.zig` | PASS: 12/12 |
| `zig test src/runtime/concurrent.zig` | PASS: 6/6 |
| `zig build test --summary all` | PASS: 196/196 in Debug and ReleaseSafe after stabilizing the pending-write cancellation regression; direct listener gate PASS: 5/5 |
| exact c=256 focused benchmark | baseline FAIL 51 timeouts → post-fix PASS 57,450/57,450 |
| direct `/render/size/1048576` probe, c=256 | PASS: 5,047/5,047 responses, zero failures |

The existing benchmark's `--payload 1048576` on `http.plaintext` is not a 1 MiB
response test; this distinction is recorded in the performance report.

### Precomputed asset store - 2026-12-25

Zig 0.17.1, Windows x64, ADR-0075.

| Check | Result |
|---|---|
| `zig build test --summary all` | PASS: 207/207 in Debug and ReleaseSafe |
| `zig build fmt` | PASS |
| `zig build compile-fail` | PASS: 8 templates |
| `node scripts/architecture.ts` | PASS |
| `node scripts/smoke.ts` | PASS: 7/7 |
