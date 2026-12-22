# ADR-0055 - Typed Context boundary adapters

- Status: Accepted
- Date: 2026-12-22
- Scope: `src/middleware/context.zig`, `src/http/root.zig`

## Context

The high-level context already exposed route/query/cookie lookup and basic
response constructors, but handlers still had to reach into lower-level HTTP
modules for headers, JSON parsing, multipart forms and file/stream response
construction. That made the intended two-tier API incomplete without requiring
any new runtime abstraction.

## Decision

Add thin `Context` adapters for borrowed headers, request-allocator-owned JSON
parsing, caller-owned bounded multipart slots, `Response.file` and
`Response.streaming`. Export the multipart part/limit contracts from the
canonical HTTP root alongside the URL-encoded form contracts. These functions
delegate directly and do not cache, copy, dispatch or persist data.

## Alternatives

- Add reflection or a generic request binder: rejected; typed Zig calls keep
  ownership and validation visible.
- Move multipart/file policy into middleware: rejected; transport
  representation belongs to HTTP/web adapters and persistence remains an
  application decision.
- Duplicate response constructors in `Context`: rejected; wrappers delegate to
  the canonical response value contract.

## Consequences

Handlers have a coherent high-level entry point while advanced callers can
still use the lower-level modules. JSON parsing retains its `Parsed.deinit`
obligation; form and multipart slices remain borrowed from caller-owned
storage; stream and file lifetimes remain the existing response contract.

## Migration and rollback

Existing APIs remain unchanged and the adapters are additive. Removing the
wrappers would only require handlers to call the already-public lower-level
contracts again.
