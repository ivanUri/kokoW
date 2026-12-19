# Architecture progress

This batch establishes the first usable architecture layer; it does not claim
the framework is production-complete.

| Area | Readiness | Evidence | Gap |
|---|---|---|---|
| Composition and ownership | IMPLEMENTED | `ApplicationBuilder`/`Runtime` tests, including allocation-failure cleanup | OS signal wiring and hard active-task shutdown deadline |
| Modules and DI | IMPLEMENTED | Dependency-cycle and typed-registry tests | No request/transient scopes |
| Routing and middleware | IMPLEMENTED | Named/wildcard matching, safe unreserved path normalization, bounded query parsing, compiled specificity ordering, reverse URL generation, automatic OPTIONS/Allow and CORS integration tests | Query percent-decoding, dynamic route registry and product-specific CORS policy remain application-owned |
| Transport | IMPLEMENTED | Bounded worker pool, socket `operateTimeout`, cancellation-aware close, keep-alive, streaming and benchmark harness | No enforced performance threshold; cancellation depends on backend `netShutdown` |
| Koko IDL | VERIFIED baseline | `idl-check` validates IDL, native adapters, OpenAPI and TypeScript artifacts | Additional encodings and frontend integration remain separate |
| Security | IMPLEMENTED boundary | Threat model, bounded hostile-input tests, fail-closed auth/authorization and bounded rate-limit gates | Concrete credential provider, TLS, distributed coordination and telemetry remain deferred |
| Operational core | IMPLEMENTED boundary | Request/trace IDs, redacted event hooks, atomic request/connection/queue metrics, monotonic duration, health state, high-level probe routes and explicit metrics endpoint | Structured exporters and alerting remain deferred |
| Data engine | IMPLEMENTED boundary | Vendor-neutral driver contract, bounded pool leases, query/result ownership, transactions, ordered migrations, PostgreSQL libpq adapter and Runtime lifecycle/DI integration; local credentialed smoke passed | Non-PostgreSQL drivers, retry budgets, backup/recovery and production secrets remain application-owned |
| Taskboard proof | VERIFIED | 21/21 HTTP smoke checks | Browser E2E depends on Chromium |
| Minimal proof | VERIFIED | `zig build` and loopback GET returned expected text | No optional-module coverage yet |

Architecture readiness and feature readiness are tracked independently in
[`FEATURE_MATRIX.json`](FEATURE_MATRIX.json). Source presence alone never
promotes an item to `VERIFIED`.

Production deployment readiness is tracked separately in
[`PRODUCTION_CHECKLIST.md`](PRODUCTION_CHECKLIST.md). Framework verification
does not imply that TLS, identity, storage, observability exporters/tracing or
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
latency context; it intentionally does not establish a production SLA.
