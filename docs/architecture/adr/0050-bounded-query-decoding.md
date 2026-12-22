# ADR-0050 - Bounded request query decoding

- Status: Accepted
- Date: 2026-12-22
- Scope: `src/routing/path.zig`, `src/middleware/context.zig`, `src/core/application.zig`

## Context

KokoW already bounded query pairs but exposed raw query bytes to handlers. That
left percent-decoding, plus-as-space form semantics and malformed escape
handling to every application.

## Decision

`routing.parseQuery` decodes at most 32 pairs and 4096 decoded bytes into
inline storage owned by the request dispatch context. It accepts `%HH` escapes
and treats `+` as a space, while rejecting malformed escapes, empty names and
control bytes. Encoded `&` and `=` are decoded after pair splitting and remain
data rather than changing query structure.

Application dispatch parses the bounded query before invoking a route handler;
malformed query input receives a 400 response. `Context.query` returns slices
whose lifetime is limited to the current handler/middleware invocation. No
query decoder dependency or mutable global state is introduced.

## Alternatives

- Keep raw query bytes and require each application to decode them: rejected
  because it duplicates security-sensitive parsing and inconsistent malformed
  input behavior.
- Allocate one decoded string per pair: rejected because the target already
  has a fixed upper bound and inline storage gives a simpler ownership path.
- Decode reserved path delimiters: rejected because path and query have
  different route-boundary safety requirements.

## Consequences

Handlers get predictable decoded values with fixed memory bounds. Applications
that need repeated-key collection, nested query objects or another form dialect
still own that policy above `Context.query`.

## Migration and rollback

Existing unencoded queries retain their values. Applications that depended on
raw `%HH` text must read `Request.query` directly or update their handler. To
roll back, remove dispatch parsing and restore borrowed pair slices; no
external dependency or persisted format changes are involved.

