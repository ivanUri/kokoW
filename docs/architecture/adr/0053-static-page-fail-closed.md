# ADR-0053 - StaticPage fails closed on template syntax

- Status: Accepted
- Date: 2026-12-22
- Scope: `src/web/template.zig`, `tests/compile_fail`

## Context

`StaticPage` is the zero-request-cost path for application-owned HTML. Before
this decision it compiled an empty model but returned the original source
bytes, so a caller could accidentally ship `{{ value }}` or `{% if value %}`
as unresolved markup. That is a correctness and output-safety failure at the
presentation boundary.

## Decision

Reject `{{` interpolation and `{%` directive markers at comptime before a
`StaticPage` type is created. The error includes the template line and column,
and the compile-fail suite keeps this contract observable. Static pages remain
borrowed embedded bytes with the existing ETag and response ownership model.

## Alternatives

- Render static pages at runtime and silently ignore directives: rejected;
  this hides an application mistake and adds request-path work.
- Treat unresolved markers as literal text: rejected; it can publish internal
  template syntax and is inconsistent with the typed `Template` API.
- Add a runtime validator: rejected; the source is comptime-known and failure
  should happen during the build.

## Consequences

Applications must use `Template` or `Layout` for dynamic content and reserve
`StaticPage` for fully static embedded documents. The check is bounded by the
source length and introduces no runtime or dependency edge.

## Migration and rollback

Existing static pages without template markers are unchanged. A caller using
markers receives a compile-time diagnostic and must choose the dynamic API;
rollback would remove the guard and its compile-fail fixture without changing
the response representation.
