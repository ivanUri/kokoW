# ADR-0054 - Bounded URL-encoded form parsing

- Status: Accepted
- Date: 2026-12-22
- Scope: `src/http/form.zig`, `src/middleware/context.zig`

## Context

The request contract exposed headers, cookies, query parameters and JSON, and
multipart parsing already had an explicit caller-owned bounded API. The common
browser form content type was still left to each application, encouraging
unbounded or allocation-heavy parsers at the HTTP boundary.

## Decision

Add `http.form.parse` for `application/x-www-form-urlencoded`. A caller owns a
fixed `Form` value and receives borrowed decoded fields; default limits are 32
fields and 4096 decoded bytes. Content type duplication, malformed escapes,
control bytes, empty names, invalid media types and limit violations fail
explicitly. `Context.parseForm` and `parseFormWithLimits` only delegate to this
HTTP primitive.

## Alternatives

- Allocate a map per request: rejected; it obscures ownership and has no
  bounded default.
- Put form semantics in routing or application middleware: rejected; this is
  protocol representation, not dispatch or business validation.
- Reuse a third-party parser: rejected; the native runtime stays dependency-
  light and the supported grammar is deliberately small.

## Consequences

The API is suitable for ordinary bounded browser forms and does not parse
multipart uploads; those continue through `http.multipart`. Reusing a `Form`
invalidates prior borrowed slices, and callers must validate application fields
after parsing. No runtime, socket or repository dependency edge is added.

## Migration and rollback

Existing applications are unchanged. Applications can replace local
URL-encoded parsing with the new API incrementally. Rollback removes the new
HTTP module and context wrappers without changing request dispatch.
