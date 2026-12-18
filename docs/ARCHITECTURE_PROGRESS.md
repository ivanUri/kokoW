# Architecture progress

This batch establishes the first usable architecture layer; it does not claim
the framework is production-complete.

| Area | Readiness | Evidence | Gap |
|---|---|---|---|
| Composition and ownership | IMPLEMENTED | `ApplicationBuilder`/`Runtime` tests, including allocation-failure cleanup | No signal-driven drain |
| Modules and DI | IMPLEMENTED | Dependency-cycle and typed-registry tests | No request/transient scopes |
| Routing and middleware | IMPLEMENTED | Group and route middleware tests | No wildcard/named-route registry |
| Transport | SCAFFOLDED | `RequestScope`, cancellation token, deadline contract, and HTTP adapter integration | Sequential only; deadlines do not interrupt blocking socket I/O |
| Koko IDL | VERIFIED baseline | `idl-check` historical contract test | HTTP mapping still explicit |
| Security | DESIGNED | Threat model and existing bounds | No auth/TLS/rate limiting |
| Taskboard proof | VERIFIED | 21/21 HTTP smoke checks | Browser E2E depends on Chromium |
| Minimal proof | VERIFIED | `zig build` and loopback GET returned expected text | No optional-module coverage yet |

Architecture readiness and feature readiness are tracked independently in
[`FEATURE_MATRIX.json`](FEATURE_MATRIX.json). Source presence alone never
promotes an item to `VERIFIED`.

The request-scope contract is deliberately separate from concurrent transport.
`RequestScope` models accepted → reading → dispatching → writing → closed and
carries cancellation/deadline values into `Context`; the adapter still serves
one request per connection in a blocking loop.
