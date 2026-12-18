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

- `src/app.zig` owns request dispatch, context, route groups and middleware
  ordering.
- `src/router.zig` owns path grammar, matching and conflict checks.
- `src/core/*` owns startup composition, module dependency validation,
  lifecycle state and typed service lookup.
- `src/http.zig` owns HTTP values and bounded JSON helpers.
- `src/server.zig` adapts the runtime to the current sequential HTTP/1
  transport. It is not the application composition layer.
- Koko IDL owns IDL parsing, semantics and code generation. KokoW owns the
  future versioned HTTP mapping adapter.

## Current non-goals

Concurrent connection serving, deadlines, cancellation, keep-alive, chunked
requests, TLS, HTTP/2, security adapters, generated HTTP bindings and OpenAPI
are not claimed as implemented by this batch. Their intended extension points
are recorded in [DECISIONS.md](DECISIONS.md) and [CONTINUE.md](../CONTINUE.md).
