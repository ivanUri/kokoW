# KokoW architecture overview

KokoW is a native Zig framework with a small transport-independent dispatch
core. The architecture is intentionally layered so an application can use only
the builder and router, while optional modules add services, contracts or
transport integrations.

```text
Application builder
  ├─ module dependency graph
  ├─ typed non-owning service registry
  ├─ route and middleware tables
  └─ lifecycle hooks
        ↓ build / freeze
Immutable runtime owner
  ├─ application dispatch
  ├─ request context and route groups
  └─ transport adapter (std.Io + std.http.Server)
```

The build sequence is:

```text
Create → Configure → Register modules/services/routes
       → Resolve module dependencies → Validate → Freeze → Start
       → Serve → Drain → Shutdown → Deinit
```

`App.init` remains available for small applications and compatibility. The
`ApplicationBuilder` owns the allocated route/middleware tables and the
runtime service registry; handlers only borrow request-scoped data. Services
are pointers supplied by the application, so ownership and synchronization
remain explicit.

## Boundaries

- `src/core/application.zig` owns application dispatch and composition.
- `src/routing/*` owns path grammar, matching, route groups and conflict checks.
- `src/middleware/*` owns context and middleware ordering.
- `src/core/*` owns startup composition, module dependency validation,
  lifecycle state and typed service lookup.
- `src/http/*` owns HTTP values, bounded JSON helpers and HTTP/1 framing.
- `src/runtime/*` adapts listener, connection and transport lifecycle through
  the `Dispatcher` contract; it does not own application composition.
- `src/integrations/database.zig` owns the vendor-neutral database pool,
  transaction, migration and lifecycle/DI contract; concrete vendor drivers
  remain optional leaves.
- Koko IDL owns IDL parsing, semantics and code generation. KokoW owns the
  versioned HTTP mapping adapter and separate OpenAPI/TypeScript projections.

## Current non-goals

Concrete TLS/auth providers, HTTP/2, native WebSocket upgrade I/O, frontend
framework integration, concrete database drivers and backup/recovery tooling
remain intentionally deferred.
Their extension points
are recorded in [STRUCTURE.md](STRUCTURE.md) and [MIGRATION_REPORT.md](MIGRATION_REPORT.md).
