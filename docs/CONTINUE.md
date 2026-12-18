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
- Hardened builder ownership, lifecycle rollback, module validation and typed
  service identity; allocation-failure cleanup is covered.
- Added a real request-scope contract with cancellation, deadlines and server
  integration, without claiming concurrent serving or interruptible socket I/O.

## Next safe batch

1. Implement bounded concurrent serving behind the request-scope contract;
   add socket-level timeout behavior and load/failure evidence.
2. Add wildcard/OPTIONS route semantics only with conflict tests.
3. Define versioned KokoW HTTP mapping metadata and connect one generated
   endpoint; do not modify Koko IDL semantics.
4. Add allocator-failure and hostile-input fixtures beyond the current core
   allocation-failure test.
5. Add a benchmark harness and report actual p50/p95/p99, allocations and
   binary size before making performance claims.

## Known blockers

- Current `std.http.Server` adapter is sequential and one request per
  connection; `RequestScope` does not interrupt blocking reads/writes.
- No TLS, authentication, sessions, rate limiting or storage adapter is
  implemented.
- Browser E2E requires a compatible Chromium executable.
- Cross-platform CI results are not inferred from local macOS tests.
