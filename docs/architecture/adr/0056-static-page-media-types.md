# ADR-0056 - StaticPage supports explicit media types

- Status: Accepted
- Date: 2026-12-22
- Scope: `src/web/template.zig`

## Context

`StaticPage` already provided compile-time syntax rejection, borrowed embedded
bytes and an ETag, but its convenience response was fixed to HTML. Applications
with embedded XML, text or other immutable documents had to reconstruct a
response manually and could accidentally omit the static-page headers.

## Decision

Keep `StaticPage.response()` as the HTML convenience and add
`responseWithContentType(content_type)`. The explicit media type is borrowed
from the caller, while the body, ETag and cache policy remain the existing
comptime-owned values. Conditional request matching remains an HTTP/web asset
adapter concern rather than entering the template module.

## Alternatives

- Add a content-type parameter to `StaticPage`'s type constructor: rejected;
  it would make source/media metadata less composable and break the simple
  static-page API.
- Let the template module parse `If-None-Match`: rejected; request policy is
  owned by HTTP/static-resource adapters.
- Continue manual response construction: rejected; it duplicates cache-header
  policy and makes the safe static path easier to bypass.

## Consequences

Embedded XML/text routes can reuse the same fail-closed static contract. The
caller remains responsible for supplying a valid media type and for any
conditional response policy. No allocation or runtime dependency is added.

## Migration and rollback

Existing `response()` callers are unchanged. The additive helper can be
removed without changing the compiled body or existing HTML response path.
