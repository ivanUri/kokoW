# Architecture decisions

## ADR-001 — Keep `App.init` and add a builder

`App.init` is retained for the small, existing API and direct tests. The new
`ApplicationBuilder` is the composition boundary for modules, services and
lifecycle. This gives minimal applications a short path and gives larger
applications an explicit ownership point without breaking existing users.

## ADR-002 — Typed non-owning DI

Services are registered with `provide(comptime T, *T)` and resolved with
`Context.service(T)`. The registry stores a type identity and erased pointer,
but does not construct values, inspect fields, or own deinitialization. This
keeps dependency selection explicit and avoids a runtime reflection container.

## ADR-003 — Compile-time route groups

`group("/api", middleware)` and `nested` compose literal prefixes and scoped
middleware at compile time. Dynamic route registration remains possible through
`Builder.addRoute` during startup. Runtime dispatch sees only the final route
table, so groups do not add hot-path allocation.

## ADR-004 — Module callbacks configure before freeze

Modules declare names and dependencies and receive the builder as an opaque
configuration context. The registry validates missing dependencies and cycles,
then invokes callbacks in dependency order. Once built, routes, services and
module registration cannot be changed.

## ADR-005 — IDL ownership split

Koko IDL continues to own WebIDL parsing, semantics and generated type
primitives. KokoW will own versioned HTTP mapping metadata, route binding,
status mapping and dispatch. KokoW will not embed or reimplement the compiler.

## ADR-006 â€” Versioned generated HTTP adapter

The KokoW-owned HTTP projection is a separate version-1 mapping document. A
Node tooling adapter and versioned template generate typed native route
adapters around Koko IDL output; the normal runtime remains compiler-free.
See [ADR-0002](adr/0002-versioned-http-mapping.md).

## ADR-007 â€” Contract field validation and structured errors

Generated adapters own a versioned request-field policy for required,
optional/default values and stable JSON error envelopes. This keeps Koko IDL
semantics unchanged while making HTTP failures predictable. See
[ADR-0003](adr/0003-contract-field-validation.md).

## ADR-008 â€” Deterministic multi-operation mappings

Mapping operations remain in source order and generate a typed route tuple;
each handler is checked against its generated Koko IDL service signature. See
[ADR-0004](adr/0004-multi-operation-http-mapping.md).

## ADR-009 - Deterministic OpenAPI and TypeScript artifacts

OpenAPI 3.1 and a fetch-based TypeScript client are generated from the same
versioned HTTP mapping, with drift and fake-fetch compatibility checks. The
artifacts remain optional tooling outside the Zig runtime. See
[ADR-0005](adr/0005-openapi-typescript-artifacts.md).

## ADR-010 - Optional post-upgrade WebSocket transport

Koko WebSocket is pinned and wrapped only in an opt-in runtime adapter; KokoW
continues to own socket, TLS, deadline, cancellation and application policy.
See [ADR-0006](adr/0006-optional-websocket-transport.md).

## ADR-011 - Listener shutdown and bounded drain controller

`serveWithShutdown` closes the listener on an application-owned shutdown
request, rejects new accepts and drains accepted worker tasks. Signal wiring
and hard cancellation remain host/application responsibilities. See
[ADR-0007](adr/0007-graceful-shutdown-controller.md).

## ADR-012 - Fail-closed authentication and authorization gate

`security.auth.require` resolves an application-owned guard, returns 401/403
for failed identity/policy checks, and exposes an authorized principal to the
handler. Credential formats and providers remain application-owned. See
[ADR-0008](adr/0008-auth-authorization-gate.md).

## ADR-013 - Bounded application-keyed rate-limit gate

`security.rate_limit.Limiter` uses fixed-capacity storage and an application
provided key/clock, while `security.rate_limit.enforce` fails closed when the
policy is absent and returns stable 429/`Retry-After` responses. Distributed
coordination, trusted proxy/IP extraction and metrics remain application-owned.
See [ADR-0009](adr/0009-bounded-rate-limit-gate.md).

## ADR-014 - Operational core instrumentation and health state

The runtime assigns a borrowed request ID, validates/propagates W3C trace
identifiers, emits only method/path/status/duration metadata, updates
process-local request/connection/queue metrics and exposes health plus safe
liveness/readiness helpers. Query strings, headers and bodies are deliberately
excluded from the framework record. Application sinks, exporters, alerts and
actual probe routes remain outside the transport core.
See [ADR-0010](adr/0010-operational-core-instrumentation.md).

## ADR-015 - Route completeness and explicit CORS policy

Routes now support named reverse generation, trailing wildcard capture and
deterministic static/parameter/wildcard precedence. The application emits
automatic `OPTIONS/Allow` responses and may attach an explicit validated CORS
policy; preflight origin, method and requested-header checks are enforced.
Dynamic registration and product-specific origin trust remain outside the
router. Safe path normalization and compiled route ordering are specified in
[ADR-0012](adr/0012-safe-path-normalization-and-compiled-route-index.md).

## ADR-016 - Vendor-neutral database engine boundary

KokoW now owns the database pool, lease, transaction, result, migration and
lifecycle/DI contracts while an application-owned `Driver` owns the concrete
database protocol and authentication. See [ADR-0013](adr/0013-vendor-neutral-database-engine.md).

## ADR-017 - Optional PostgreSQL libpq adapter

The first concrete database adapter lives under `src/integrations/postgres.zig`
and is consumed by `examples/koko-api`. It links the installed PostgreSQL
`libpq` through Zig 0.17 `translate-c`; it does not enter the default KokoW
build. See [ADR-0014](adr/0014-postgres-libpq-adapter.md).

## ADR-018 - Process-first dotenv configuration

KokoW exposes a bounded, dependency-free `env.Environment` loader for
application startup. It loads process variables first and uses an optional
`.env` file only for missing keys; malformed input fails deterministically.
See [ADR-0015](adr/0015-environment-configuration.md).
