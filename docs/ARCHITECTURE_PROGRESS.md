# Architecture progress

This batch establishes the first usable architecture layer; it does not claim
the framework is production-complete.

| Area | Readiness | Evidence | Gap |
|---|---|---|---|
| Composition and ownership | IMPLEMENTED | `ApplicationBuilder` and `Runtime` tests | No signal-driven drain |
| Modules and DI | IMPLEMENTED | Dependency-cycle and typed-registry tests | No request/transient scopes |
| Routing and middleware | IMPLEMENTED | Group and route middleware tests | No wildcard/named-route registry |
| Transport | DESIGNED | Existing `std.http.Server` adapter | Sequential only; no deadlines |
| Koko IDL | VERIFIED baseline | `idl-check` historical contract test | HTTP mapping still explicit |
| Security | DESIGNED | Threat model and existing bounds | No auth/TLS/rate limiting |
| Taskboard proof | VERIFIED | 21/21 HTTP smoke checks | Browser E2E depends on Chromium |
| Minimal proof | VERIFIED | `zig build` and loopback GET returned expected text | No optional-module coverage yet |

Architecture readiness and feature readiness are tracked independently in
[`FEATURE_MATRIX.json`](FEATURE_MATRIX.json). Source presence alone never
promotes an item to `VERIFIED`.
