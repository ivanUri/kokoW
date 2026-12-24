# KokoW architecture structure

Status: locked architecture after migration from commit `8840411`.

This document defines the canonical boundaries. The implementation status and
evidence are machine-readable in [MODULE_MATRIX.json](./MODULE_MATRIX.json),
and the before/after accounting is in [MIGRATION_REPORT.md](./MIGRATION_REPORT.md).

## Canonical layout

```text
kokoW/
├── src/
│   ├── root.zig
│   ├── core/
│   ├── runtime/
│   ├── http/
│   ├── routing/
│   ├── middleware/
│   ├── services/
│   ├── contract/
│   ├── security/
│   ├── web/
│   ├── observability/
│   ├── integrations/
│   └── testing/
├── tools/
│   ├── cli/
│   ├── codegen/
│   └── templates/
├── packages/
│   ├── client-ts/
│   └── frontend-integration/
├── frontend/                 # separate Next.js application; never native runtime
├── examples/
├── tests/
│   ├── unit/
│   ├── integration/
│   ├── conformance/
│   ├── contract/
│   ├── security/
│   ├── fuzz/
│   └── e2e/
├── benchmarks/
│   └── performance/
│       ├── adapters/
│       ├── configs/
│       ├── harness/
│       ├── workloads/
│       ├── fixtures/
│       ├── profiling/
│       ├── baselines/
│       ├── results/
│       ├── reports/
│       ├── regression/
│       └── tests/
├── scripts/
├── docs/
├── .github/
├── build.zig
└── build.zig.zon
```

`src/testing/` is the framework testing support subsystem. `tests/` contains
repository-level test suites. Neither is a substitute for the other.

The high-level core facade exposes `Application` and `RouteGroup`, while the
stable root exposes `Application.withCors` and opt-in `mountApiDocs`. A route group
is only a registration convenience over `routing.Group`; it does not create a
second router or runtime. Prefixes and scoped middleware are compiled into the
same immutable route table consumed by `ApplicationBuilder`.

The testing subsystem exposes `TestClient`, an in-memory adapter over the real
HTTP/1 dispatcher. It is test-only convenience code and does not duplicate
production routing or transport ownership.

`mountApiDocs` mounts the canonical `web.api_docs` assets and OpenAPI document
at the documented paths. It is never enabled implicitly, so production
applications remain docs-free unless they explicitly opt in.

The stable root also exposes `installDatabase` and `mountHealthProbes` for
high-level applications. They compose the existing database lifecycle/migration
contract and runtime health state; they do not add a second pool, lifecycle
engine or probe state machine.
`DatabaseSetup.migrate_on_start` lets a release job own migrations while the
serving process still owns the pool lifecycle; the default remains enabled for
development. See ADR-0045.

`mountMetricsEndpoint` and `Application.withMetrics` expose the existing
transport-neutral atomic counters through an explicit bounded `/metrics`
endpoint. `ObservabilityHooks.structured` formats redacted request metadata as
bounded JSON lines through an application-owned writer; the framework never
owns the destination stream.

## Responsibilities and contracts

| Boundary | Owns | Must not own |
|---|---|---|
| `core` | composition, configuration, lifecycle, shared contracts and process-first environment loading | sockets, HTTP parsing, application business state |
| `runtime` | listener, connection, transport I/O, deadlines, cancellation, dispatch execution | route matching policy, IDL compiler semantics |
| `http` | method/target/headers/body/response types, protocol validation and framing contracts | listener ownership, application services |
| `routing` | route registration, matching, params, bounded path normalization and query decoding | socket/transport details |
| `middleware` | ordered request/response interception contracts, borrowed request helpers and high-level response conveniences | socket access and business persistence |
| `services` | typed registry and service lifecycle contracts | global mutable application state |
| `contract` | Koko IDL adapter boundary, versioned HTTP mapping, field validation and generated contract consumption; compiler revision is pinned at build time | a duplicate IDL compiler or HTTP server |
| `security` | security policy interfaces and enforcement adapters | mandatory provider dependencies in core |
| `web` | web-facing adapters, compile-time HTML rendering, HTML-context validation and rendering integration points | transport internals |
| `observability` | logging/metrics/tracing interfaces and optional sinks | request ownership or business decisions |
| `integrations` | optional external-system adapters | dependencies required by core |
| `testing` | deterministic fixtures, test doubles and harness contracts | production runtime state |

The runtime derives the listener's pending admission backlog from its existing
connection-thread and queue budgets; this does not increase handler
concurrency or change socket ownership. See ADR-0073 for the boundary decision
and rollback rule.

## Dependency rules

The matrix is the source of truth for allowed subsystem imports. The intended
direction is:

```text
contract ─┐
          ├──> core contracts
http ─────┘
  ▲
  ├── routing
  ├── middleware
  └── runtime ───> dispatch interface ─── application

services ───> core
security ───> core/http/middleware/observability
integrations ───> core/contract/observability
```

The diagram describes contracts, not direct implementation imports. In
particular:

- HTTP primitives are independent of application modules.
- Routing may consume HTTP request metadata but never a socket or listener.
- Routing owns only bounded query syntax and the single URL decode; application
  DTOs consume decoded values and repeated-key policy remains above the
  framework boundary. Query/form metadata uses copy-safe inline ranges.
- Middleware depends on request/response contracts, never on transport.
- `Context` request/response helpers delegate to canonical HTTP constructors,
  bounded form parsers and request-scoped allocation; they do not create a
  second runtime or persistence owner. See ADR-0051, ADR-0054 and ADR-0055.
- Runtime calls an explicit dispatch interface; it does not import an example.
- Contract adapters map generated types to application handlers without owning
  the HTTP runtime.
- KokoW HTTP mapping metadata is versioned separately from WebIDL; its
  generator lives under `tools/codegen` and consumes templates under
  `tools/templates`.
- Generated transport adapters bind path/query values through the borrowed
  middleware context; `native_input_fields` is the explicit mapping boundary,
  so the framework does not invent a parallel request schema.
- Optional integrations are leaf adapters from the perspective of core.
- `src/integrations/database.zig` owns the vendor-neutral pool, lease,
  transaction, migration and lifecycle contract; vendor protocol code remains
  in optional application drivers.
- `src/core/env.zig` owns the bounded dotenv parser and process-variable
  precedence contract; it never mutates global process state.
- `src/root.zig` may re-export public symbols, but is not an implementation
  dependency escape hatch. A legacy path can survive temporarily only as an
  explicitly marked facade importing the canonical module; it may not contain
  a second implementation.

The architecture validator follows relative imports in Zig and TypeScript,
ignores standard-library/external package imports, reports disallowed edges and
detects cycles with a DFS heuristic. It is intentionally conservative: an
unresolved relative import is a validation error, not an assumption that the
edge is safe.

## Ownership and lifecycle contract

Each subsystem documents the owner of allocations, borrowed views and handles
at its public boundary. Constructors must clean partial state on error.
Runtime accepts ownership of listener/connection resources only at the dispatch
boundary; handlers receive scoped borrows. HTTP parsers own bounded buffers;
`Response.deinit` releases a rejected or otherwise abandoned `BodyStream`,
while serialization owns the transferred stream through HEAD and writer-failure
paths;
routers own immutable route tables after freeze; service registries are typed
and non-owning unless their contract explicitly says otherwise. Shutdown must
close or join resources in reverse dependency order and must be safe to retry.
Database pool metadata and connection handles are owned by the application
`Database` instance; Runtime lifecycle hooks start/stop it, while query results
own copies through their result arena.

## Error model

Errors are boundary-specific and preserve protocol meaning. Validation errors
must be distinguishable from transport cancellation, timeout, resource
exhaustion and application errors. Unsupported behavior remains an explicit
error or documented extension point; it must not return a false success.
Every new error path needs a deterministic test at the owning boundary.

## Testing expectations

- `tests/unit`: local invariants and ownership/error paths.
- `tests/integration`: cross-subsystem dispatch and lifecycle seams.
- `tests/conformance`: HTTP and wire-level behavior.
- `tests/contract`: generated Koko IDL contract compatibility.
- `tests/security`: hostile input and policy enforcement.
- `tests/fuzz`: parser and boundary fuzz targets.
- `tests/e2e`: runnable examples and browser-facing flows.
- `benchmarks`: repeatable measurements only; no performance claim from a
  build or smoke test.

`benchmarks/performance` is the official Performance Lab boundary. Zig owns
native workload applications and TypeScript owns orchestration, process
supervision, response-contract validation, resource sampling, statistics,
regression comparison and report generation. Resource monitoring is isolated
in a child worker; the runner records effective configuration, immutable
checksums, open/closed load mode, connection lifecycle and attempted versus
successful requests. Generated runs are immutable artifacts and are not
production dependencies. Each runnable adapter pack owns a pinned upstream
commit, dependency lock, structured build/runtime execution contract, route
contract and evidence state in `adapters/<id>/adapter.json`; an adapter without
those facts is `NOT_SUPPORTED`, never a placeholder score. Contract v4 records
request-derived variants, echo checksums and observable chunked streaming.
The result contract includes spawn/listen/first-valid-response phases, sampled
RSS/CPU, MAD/CV regression evidence and explicit `REGRESSION`, `INVALID`,
`INCONCLUSIVE` and `NOT_RUN` states. See ADR-0064.

The existing colocated tests remain valid during migration, but a subsystem is
not considered migrated until its tests move with its implementation or an
ADR explains why the test boundary is intentionally different.

## ADR process

Architecture decisions live in `docs/architecture/adr/` as numbered Markdown
files. A decision must include Context, Decision, Alternatives, Consequences,
Migration/Rollback and Status. Update this document and the module matrix in
the same change. The CI architecture job is the enforcement point for paths,
boundaries, forbidden monoliths and cycles.

## Migration gate

The gate is deliberately strict. Legacy implementation files are removed or
must be public re-exports only, and every required path must exist. The job
exits nonzero if a future change adds implementation to the old shape.

The contract subsystem merges transport-owned path/query fields with JSON
before decoding the generated IDL input; it rejects body collisions and
does not own IDL type semantics. See ADR-0018.

CLI templates resolve codegen scripts from the framework dependency (rather
than the worktree location). API/fullstack template routes consume generated
IDL output; the generated SDK lives outside native runtime. See ADR-0019.

Contextual contract routes opt in to the request Context while retaining
the generated IDL request and response signatures. Application-owned
error mapping and repository services stay outside the framework core.
See ADR-0020.

Database pool connection growth reserves slots without holding the pool
lock across network dialing; optional driver health checks retire idle
handles without replaying SQL. Connection and server-side query budgets are
owned by the optional driver. See ADR-0021.

The optional `security.credentials` provider owns opaque bearer/session
credential parsing, bounded process-local storage, revocation and CSRF
enforcement. It depends only on HTTP and middleware contracts and standard
library cryptography. Applications own issuance after identity verification,
monotonic clock and store lifetime.

`web.assets.Bundle` implements explicit public asset manifests and conditional
responses without filesystem access. `http.multipart` and `http.form` own
borrowed, bounded browser-form parsing; persistence, filenames and field
validation remain application policy. Neither introduces runtime transport
dependencies.

Runtime owns drain admission, connection cancellation, worker joins and
the optional process signal bridge. HTTP owns upgrade metadata/validation
and borrowed file response representation. Runtime writes the 101 and hands
the buffered transport to a route-selected callback; the optional pinned
Koko WebSocket adapter owns framing. Web owns bounded download policy
over application-owned regular-file handles, never client-selected paths.

Core environment owns bounded process-only and mounted-file secret loading.
Application config owns which secret to read and release-migration policy;
the PostgreSQL adapter wipes its owned connection-string copy. Backup and
restore remain deployment tooling in the example/CI, not runtime dependencies.

Scaffold source lives only under `tools/cli/src/templates/project` (see
[ADR 0026](adr/0026-starter-project-layout.md)). HTTP generator templates remain
under `tools/templates`.

The CLI owns the dev watcher and its process tree. It also delegates run/check
and doctor diagnostics to existing project/toolchain commands and emits
non-overwriting source leaves without mutating the composition root. Clean
scaffolds and the PostgreSQL example provide live application evidence. See
[ADR 0041](adr/0041-dev-watch-and-example-evidence.md) and ADR-0052.

`koko-app` composes the KokoB lifecycle and storage boundary for KokoWatch and
versioned typed CRUD. PostgreSQL remains an optional framework integration and
example concern, not a runtime dependency of this app. See [ADR 0047](adr/0047-koko-app-kokob-primary-storage.md).

The web asset manifest negotiates optional precompressed public bytes, and
the upload store atomically publishes a validated blob in a borrowed private
directory. See [ADR 0043](adr/0043-precompressed-public-assets.md).

The optional WebSocket adapter can enable the existing codec heartbeat when
the transport owner polls the session. The blocking serve loop has no timer
wakeup. See [ADR 0044](adr/0044-websocket-poll-driven-heartbeat.md).

Finite socket timeouts remain runtime-owned. On Windows the runtime issues socket
reads and writes itself so it can bound and cancel them; see
[ADR 0067](adr/0067-windows-overlapped-socket-io.md).
The runtime also creates the listening socket, so two servers cannot share a
port; see [ADR 0068](adr/0068-exclusive-listening-socket.md).
Request head and body share one absolute read deadline, and socket timeouts are
finite by default; see [ADR 0065](adr/0065-absolute-request-read-deadline.md).
Connection threads are bounded separately from handler slots; see
[ADR 0066](adr/0066-connection-threads-and-response-resources.md).
Waiting connections are parked outside those threads by `runtime/parker.zig`;
see [ADR 0074](adr/0074-park-idle-connections.md).
Cancellation is terminal and shuts down both socket directions before the
runtime releases the handle, so blocked Windows reads can join safely; see
[ADR 0059](adr/0059-cancellation-shutdown-ownership.md).

The optional OpenAPI explorer lives in `src/web/api_docs.zig`; applications
provide and mount the assets. See [ADR 0028](adr/0028-optional-openapi-explorer.md).

`src/web/template.zig` owns the compile-time HTML rendering contract. It
produces typed Writer operations for escaped interpolation, conditionals,
loops, layout slots, components and static pages. Raw HTML and URL values are
explicit types; `StaticPage` fails at compile time if template syntax is
present and supports explicit media types without taking conditional-request
policy, while streaming state is released by Runtime after serialization. The
engine is an optional presentation adapter and does not own HTTP dispatch.
Root model paths remain available through nested lexical scopes and compile-time
search is bounded by the standard library primitive. See ADR-0048, ADR-0049,
ADR-0053, ADR-0056 and ADR-0058.

The PostgreSQL example owns its identity provisioning and record ownership
policy; see [ADR 0029](adr/0029-postgres-crud-owner-boundary.md).

The PostgreSQL example also owns durable create receipts and authenticated
write admission; see [ADR 0030](adr/0030-item-create-replay-and-write-admission.md).

Typed services use distinct per-type storage identities in optimized builds;
see [ADR 0031](adr/0031-service-token-identity.md).

The example owns database role grants and liveness/readiness wiring;
see [ADR 0032](adr/0032-release-roles-and-probes.md).
