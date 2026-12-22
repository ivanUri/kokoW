# ADR-0059 - Cancellation shuts down both socket directions

- Status: Accepted
- Date: 2026-12-22
- Scope: `src/runtime/socket.zig`

## Context

`Socket.cancel` must wake a blocked transport operation and preserve the
runtime's join-before-close ownership contract. The previous implementation
selected receive-only or send-only shutdown based on which operation was
active. On the Zig 0.17.1 Windows threaded backend, receive-only shutdown can
leave a pending TCP receive incomplete; the worker then cannot join within the
test deadline and the socket owner cannot safely close its handle.

## Decision

Cancellation is terminal for the connection and always calls
`stream.shutdown(.both)`. The cancellation flag remains idempotent, and
`Socket.close` still waits for active operations and controls before closing
the owned stream. This keeps cancellation transport-owned and does not alter
application dispatch or HTTP semantics.

## Alternatives

- Keep direction-specific shutdown: rejected because it does not reliably wake
  pending Windows receives.
- Close immediately from `cancel`: rejected because it could invalidate a
  handle or stack-backed I/O operation before the worker joins.
- Add a platform-only polling loop: rejected; it duplicates transport logic
  and does not improve the ownership boundary.

## Consequences

Cancellation now deterministically terminates both directions and wakes the
blocked read/write path on the supported backends. Callers must treat a
cancelled socket as unusable, which matches the existing terminal cancellation
flag and `error.Canceled` contract. The cancellation regression remains a
Windows test, with the expected backend `PIPE_DISCONNECTED` diagnostic
normalized by the existing error path.

## Migration and rollback

No public type or call-site migration is required. Rollback would restore
direction-specific shutdown and re-open the Windows blocked-read regression.
