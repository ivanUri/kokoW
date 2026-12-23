# Architecture progress

This batch establishes the first usable architecture layer; it does not claim
the framework is production-complete.

| Area | Readiness | Evidence | Gap |
|---|---|---|---|
| Composition and ownership | IMPLEMENTED | `ApplicationBuilder`/`Runtime` tests, allocation-failure cleanup, process signals and bounded cooperative drain | Supervisor hard-stop policy for uncooperative application code |
| Modules and DI | IMPLEMENTED | Dependency-cycle and typed-registry tests | No request/transient scopes |
| Routing and middleware | IMPLEMENTED | Named/wildcard matching, safe unreserved path normalization, bounded percent-decoded query parsing, compiled specificity ordering, reverse URL generation, automatic OPTIONS/Allow and CORS integration tests | Dynamic route registry and product-specific CORS policy remain application-owned |
| Transport | IMPLEMENTED | Bounded worker pool, capacity-derived listener admission backlog, socket `operateTimeout`, cancellation-aware close, keep-alive, streaming and Performance Lab correctness/regression gate | No target-deployment SLA; cancellation depends on backend `netShutdown` |
| Koko IDL | VERIFIED baseline | Pin `7c399db14b21a8d2453f98cf5666854e29107370`; `idl-check`, deterministic generation, native adapters, OpenAPI and TypeScript artifacts pass | Additional encodings and frontend integration remain separate |
| Security | IMPLEMENTED boundary | Threat model, fail-closed enforcement, bounded opaque credentials and rate limiting | Login providers, deployment TLS and distributed coordination |
| Operational core | IMPLEMENTED boundary | Request/trace IDs, redacted event hooks, bounded structured JSON lines, atomic request/connection/queue metrics, monotonic duration, health state, high-level probe routes and explicit metrics endpoint | Durable log delivery and alerting remain deployment-owned |
| Data engine | IMPLEMENTED boundary | Vendor-neutral driver contract, bounded pool leases, query/result ownership, transactions, ordered migrations, PostgreSQL libpq adapter and Runtime lifecycle/DI integration; local credentialed smoke passed | Non-PostgreSQL drivers, retry budgets, backup/recovery and production secrets remain application-owned |
| Starter and application proof | IMPLEMENTED | Native CLI smoke, generated-client PostgreSQL CRUD/recovery, container image build and browser Swagger/API smoke in hosted CI | Native macOS run and target deployment verification |

Architecture readiness and feature readiness are tracked independently in
[`FEATURE_MATRIX.json`](FEATURE_MATRIX.json). Source presence alone never
promotes an item to `VERIFIED`.

Production deployment readiness is tracked separately in
[`PRODUCTION_CHECKLIST.md`](PRODUCTION_CHECKLIST.md). Framework verification
does not imply that TLS, identity, storage, durable observability delivery or
deployment policy has been implemented for an application.

The request-scope contract is deliberately separate from the socket owner.
`RequestScope` models accepted → reading → dispatching → writing → closed and
carries cancellation/deadline values into `Context`; `runtime.socket.Socket`
adds real per-operation deadlines and shutdown-based cancellation to the
worker-owned connection.

Repository-level quality gates are executable through `zig build test`: unit,
HTTP/1 conformance, security-boundary and deterministic bounded-fuzz suites
live under their architecture taxonomy. `benchmarks/http.ts` provides a
repeatable loopback baseline and emits raw JSON with workload, platform and
latency context; `benchmarks/performance` adds correctness validation, resource
sampling and fixed regression thresholds. Neither establishes a production SLA
until representative target hardware and deployment traffic are selected.
