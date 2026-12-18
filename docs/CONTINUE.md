# Continuation checkpoint

## Completed in this batch

- Added builder-owned runtime composition in `src/core/builder.zig`.
- Added typed, non-owning services in `src/core/services.zig`.
- Added module dependency validation and lifecycle hooks.
- Added compile-time route groups and route-scoped middleware.
- Rebuilt Taskboard around module registration and injected `Store`.
- Added a minimal Zig-only example.
- Added architecture references, decisions, dependency boundaries and threat
  model.

## Next safe batch

1. Add a transport interface without changing `App` semantics.
2. Introduce explicit deadline/cancellation contracts and tests before adding
   concurrent serving.
3. Add wildcard/OPTIONS route semantics only with conflict tests.
4. Define versioned KokoW HTTP mapping metadata and connect one generated
   endpoint; do not modify Koko IDL semantics.
5. Add allocator-failure and hostile-input fixtures.
6. Add a benchmark harness and report actual p50/p95/p99, allocations and
   binary size before making performance claims.

## Known blockers

- Current `std.http.Server` adapter is sequential and one request per
  connection.
- No TLS, authentication, sessions, rate limiting or storage adapter is
  implemented.
- Browser E2E requires a compatible Chromium executable.
- Cross-platform CI results are not inferred from local macOS tests.
