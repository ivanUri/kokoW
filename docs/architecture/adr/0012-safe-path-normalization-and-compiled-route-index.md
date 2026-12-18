# ADR-0012 - Safe path normalization and compiled route index

- Status: Accepted
- Date: 2026-12-19
- Scope: `src/routing/path.zig`, `src/routing/index.zig`, `src/core/application.zig`, `src/core/builder.zig`

## Decision

Normalize request paths before route matching by decoding only RFC3986
unreserved bytes (`A-Z`, `a-z`, `0-9`, `-._~`). Reserved delimiters remain in
their encoded form, so an encoded slash such as `%2F` cannot create a new route
segment. Invalid escapes and control bytes fail with a bad request response.

Expose query parsing as a bounded, borrowed-slice API with a fixed maximum of
32 pairs. Product-specific query percent-decoding and richer query semantics
remain outside the framework boundary.

Compile route indices once during `ApplicationBuilder.build`. The index stores
route positions ordered by matcher specificity and is owned by `Runtime`.
`App` keeps a linear fallback for direct construction, while builder-created
runtimes dispatch through the immutable index. Dynamic route registration is
not introduced by this decision.

## Rationale

The normalization rule prevents path decoding from changing route boundaries or
allowing reserved syntax to cross a routing layer. The fixed query bound keeps
parser memory predictable. Compiling the stable route order once removes the
per-request specificity scan without coupling routing to a mutable trie or
transport state.

## Consequences

- Handlers receive normalized unreserved path parameters and preserved encoded
  reserved bytes.
- Route parameter slices are backed by the dispatch allocator for the complete
  response serialization lifetime.
- Runtime teardown must release the compiled index before route storage.
- Applications that need dynamic route mutation or query decoding policies must
  provide those capabilities above the framework boundary.
