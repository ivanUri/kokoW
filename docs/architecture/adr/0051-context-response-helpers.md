# ADR-0051 - Thin high-level context response helpers

- Status: Accepted
- Date: 2026-12-22
- Scope: `src/middleware/context.zig`, `src/http/request.zig`

## Context

The high-level application facade already reused the low-level dispatcher, but
a simple handler still had to import and spell the low-level response
constructors directly. That made the public API less approachable without
providing a safety benefit. Request cookie lookup was also a common borrowed
operation missing from the normalized request contract.

## Decision

Add thin `Context` helpers for `text`, `html`, `json`, `redirect` and
`redirectWithStatus`, plus a
borrowed `Context.cookie` lookup. The helpers delegate to `http.Response` and
use the existing request-scoped allocator for JSON serialization and the
redirect header slice. Redirects accept only the five HTTP redirect statuses
and reject empty or invalid header values.

Cookie lookup is allocation-free, returns the first matching name from the
Cookie header, and deliberately does not decode or verify values. Signing,
expiry, credential kind and cookie policy remain security/application-owned.

## Alternatives

- Add a second response runtime in the high-level facade: rejected because it
  would duplicate ownership and framing behavior.
- Return an owning response builder object: rejected because it would add
  intermediate state and obscure the existing `Response` lifetime contract.
- Automatically parse or verify cookies: rejected because cookie formats and
  trust policy belong to application/security integrations.

## Consequences

Typical handlers can use `ctx.html`, `ctx.json` and `ctx.redirect` while
advanced handlers retain direct access to `Response`, allocator, writer and
streaming APIs. JSON and redirect allocations remain explicit through the
request context's allocator and are released by the dispatch arena or caller
according to the existing response contract.

## Migration and rollback

Existing handlers remain source-compatible. The helpers are additive and can
be removed without changing the low-level response constructors or wire
behavior.

