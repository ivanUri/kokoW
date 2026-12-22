# ADR-0049: Stateful template context and response stream ownership

## Status

Accepted and implemented on 2026-12-22.

## Context

The first native template engine batch validated interpolation with substring
checks and rendered loop values through one erased root pointer. That made
nested loops, shadowed names, quoted HTML variants and static URL composition
unsafe or ambiguous. Runtime dispatch also needed an explicit release path when
it rejected a response and replaced it with an error response.

## Decision

Template compilation now records lexical binding depth and renders through a
bounded `RenderContext` scope chain. A stateful compile-time HTML scanner tracks
text, tag names, attribute names, quoted/unquoted values, URL attributes and
script/style/comment contexts. Dynamic names and dangerous contexts are
rejected; `SafeUrl` must occupy a complete URL attribute value. Unsupported
filters produce a compile error with line and column rather than being
discarded. Static pages expose an ETag and revalidation cache policy.

`Response.deinit` is the explicit release path for a response-owned
`BodyStream`. Runtime keeps the dispatcher result owned until all validation
and response planning can succeed, releases rejected candidates before
replacement, and transfers the single shallow stream owner to serialization for
normal, HEAD and writer-failure paths. Stream contexts remain application-owned
through their deinitializer; copies are not deep copies and must not be
released twice.

## Alternatives

- Keep searching backward through template source: rejected because it cannot
  model HTML state or branch/layout boundaries.
- Pass only the current loop item: rejected because outer lexical bindings are
  lost in nested loops.
- Release only in the normal serializer return path: rejected because invalid
  responses, cancellation and planning failures leak stream owners.
- Deep-copy arbitrary stream contexts: rejected because the framework cannot
  know how to copy application-owned state safely.

## Consequences

More validation happens at compile time and malformed templates fail before
runtime parsing. The scope and scanner state are bounded fixed-size data, and
rendering remains direct-to-writer. Applications must treat a streaming
response as a move into the runtime and provide an idempotent-safe ownership
boundary if they create additional response copies.

## Migration and rollback

Existing templates remain source-compatible unless they relied on unsupported
filters, dynamic HTML names, unsafe contexts or URL prefix/suffix composition;
those cases now fail with an actionable diagnostic. Existing `BodyStream`
values without a deinitializer remain valid. Rollback can remove
`Response.deinit` calls and the scanner/scope implementation together with the
new tests, but must also revert the matching ownership documentation and webv2
submodule pin.
