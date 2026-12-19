# Continuation checkpoint

## Completed in this batch

- Locked the canonical subsystem tree in `docs/architecture/STRUCTURE.md` and
  `docs/architecture/MODULE_MATRIX.json`.
- Moved HTTP primitives to `src/http/`, application dispatch to
  `src/core/application.zig`, routing to `src/routing/`, middleware to
  `src/middleware/`, services to `src/services/`, and runtime server/connection
  to `src/runtime/`.
- Removed the legacy implementation files at `src/app.zig`, `src/http.zig`,
  `src/router.zig`, `src/server.zig` and `src/core/services.zig`.
- Preserved the public `kokow` API through `src/root.zig` and added integration
  tests for dispatch, keep-alive and streaming.
- Added `scripts/architecture.ts`, CI enforcement, ADR-0001 and a before/after
  migration report.
- Added version-1 KokoW HTTP mapping metadata, a versioned adapter template and
  a deterministic generator around Koko IDL.
- The Echo contract now uses the generated typed HTTP route in `idl-check`.
- Added mapping-owned required/default/optional field rules and structured JSON
  error responses for malformed, missing, unknown and invalid fields.
- Added deterministic multi-operation mappings with compile-time typed handler
  tuples and preserved the single-operation compatibility API.
- Added deterministic OpenAPI 3.1 and TypeScript client generation from the
  same mapping, committed client artifacts, drift checking and a fake-fetch
  compatibility check.
- Added an opt-in Koko WebSocket post-upgrade adapter with explicit event
  lifetime, masking, output backpressure and close-timeout tests.
- Added `server.serveWithShutdown` and an application-owned shutdown controller
  that stops listener admission and drains accepted worker tasks.
- Added a fail-closed authentication/authorization gate with tested 401/403
  behavior and request principal propagation.
- Added a bounded application-keyed rate-limit gate with fixed-capacity storage,
  expired-slot reuse and stable 429/Retry-After behavior.
- Added operational core hooks: request IDs, redacted request records,
  process-local atomic metrics and runtime health/readiness transitions.
- Added W3C `traceparent` validation/propagation, runtime connection/queue/
  timeout metrics and safe liveness/readiness response helpers.
- Added named routes, trailing wildcard matching, reverse URL generation,
  automatic `OPTIONS/Allow` and validated CORS preflight handling.
- Added safe RFC3986-unreserved path normalization, bounded query parsing and
  an immutable compiled route index owned by `Runtime`.
- Added the vendor-neutral database engine: driver callbacks, bounded pool
  leases, query/result ownership, transactions, migrations and typed-service /
  lifecycle installation through `Database.install(&builder)`.
- Added the optional PostgreSQL `libpq` driver and `examples/koko-api` with
  migration-backed CRUD endpoints for `curl`; local credentialed migration and
  CRUD smoke passed.
- Added the dependency-free `w.env.Environment` loader with process-variable
  precedence, bounded `.env` parsing and an application `.env.example`.
- Added high-level route groups, named route helpers, CORS configuration and
  the in-memory `TestClient` over the real HTTP/1 adapter.
- Added the stable-root `mountApiDocs` helper with opt-in Swagger/OpenAPI
  routes and local assets.
- Added stable-root `installDatabase` and `DatabaseSetup` helpers for typed
  database lifecycle, migrations and seed hooks.
- Added stable-root `mountHealthProbes`, backed by runtime lifecycle health
  state, with automatic `/live` and `/ready` route registration.

## Next safe batch

1. Add an ADR before any boundary or dependency change.
2. Migrate more tests into the taxonomy only when that does not change runtime
   behavior.
3. Add a metrics HTTP exporter and structured-log/trace sinks only after their
   ownership contracts and ADRs are written; keep native upgrade I/O separate
   from the WebSocket codec.

## Known blockers

- JWT/OAuth/password identity providers, TLS, distributed rate-limit
  coordination/telemetry and observability exporters remain application or
  deployment-owned.
- Native WebSocket HTTP upgrade/socket integration remains application-owned;
  only the bounded post-upgrade protocol adapter is implemented.
- Query percent-decoding, dynamic route registration, non-PostgreSQL vendor
  database drivers, production backup/recovery and storage-specific retry
  policy remain deferred by design. The compiled route index is ordered by
  route specificity; it is not a mutable dynamic trie.

The production completion sequence is tracked in
`docs/PRODUCTION_CHECKLIST.md`; public identity, TLS and deployment drills are
remaining application/deployment work rather than hidden core dependencies.
- Cross-platform CI results are not inferred from local macOS tests.
- Browser E2E requires a compatible Chromium executable.
