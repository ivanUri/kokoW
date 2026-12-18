# ADR-0015: High-level application facade

## Context

Most applications should not need to assemble allocator policy, route tables,
service registration and runtime dispatch manually. Advanced applications must
still retain the existing builder/runtime API and its ownership guarantees.

## Decision

`src/core/high_level.zig` exposes `w.Application`. It delegates every route,
middleware, service, module and lifecycle registration to the canonical
`ApplicationBuilder`. `run` builds and serves the same `Runtime` through the
existing runtime server with loopback/8080 defaults. It does not introduce a
second router, allocator owner or runtime.

## Consequences

Applications get short `get`, `post`, `put`, `patch` and `delete` methods plus
safe local defaults. `build()` remains available for explicit lifecycle and
transport control. The facade cannot remove the caller's responsibility to keep
borrowed service values alive.

## Migration and rollback

Existing `App`, `ApplicationBuilder`, `Runtime` and `w.server` APIs remain
unchanged. Removing the facade only affects new high-level consumers.

## Status

Accepted.
