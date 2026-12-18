# ADR-0006: Optional post-upgrade WebSocket transport

- Status: accepted
- Date: 2026-12-18
- Scope: `src/runtime/websocket.zig`, `koko-websocket`

## Context

KokoW's HTTP runtime currently owns accepted sockets, deadlines, cancellation
and HTTP/1 framing. Koko WebSocket provides a Zig 0.17.1-compatible RFC 6455
codec and nonblocking driver, but intentionally does not own sockets, TLS,
allocators or application policy. Mixing those responsibilities into the HTTP
server would make upgrade ownership and close behavior ambiguous.

## Decision

Pin Koko WebSocket to an exact commit and expose it only through the opt-in
`src/runtime/websocket.zig` adapter. The adapter wraps the dependency's
`Nonblocking` driver and preserves its ownership rules:

- KokoW/application code owns HTTP upgrade validation, socket/TLS I/O,
  deadlines, cancellation, serialization and close transport.
- The adapter owns only protocol state, bounded message storage and pending
  encoded output supplied by the caller.
- Events borrow message storage and are valid until the next receive call;
  retained messages must be copied by the application.
- Backpressure is explicit: callers stop reading or producing messages until
  `pending()` has drained through `written()`.
- The default build remains independent of Koko WebSocket. The optional
  `websocket-check` step compiles and tests the adapter.

## Alternatives considered

1. Add WebSocket to the default `kokow` module: rejected because the core
   runtime must remain usable without optional transport dependencies.
2. Let the dependency accept sockets or own TLS: rejected because listener,
   security and lifecycle policy belong to KokoW/application boundaries.
3. Copy the codec into `src/runtime`: rejected because it duplicates an
   independently tested RFC 6455 implementation and creates upgrade drift.

## Consequences

The repository now has a verified optional post-upgrade protocol boundary,
including event lifetime, masking direction and output-drain tests. This does
not claim a complete WebSocket server: native HTTP upgrade handling, TLS,
socket readiness registration and application authentication remain outside
the adapter.

## Migration and rollback

Existing HTTP builds and public APIs are unchanged. Consumers opt in through
the build flag and provide their own upgrade/socket loop. Rollback removes the
optional dependency and adapter step without changing HTTP runtime state.
