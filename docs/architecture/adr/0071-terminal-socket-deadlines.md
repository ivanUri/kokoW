# ADR-0071: Retire a socket after a submitted I/O deadline expires

## Status

Accepted. Completes the deadline safety contract established by ADR-0067.

## Context

`Socket` may return `error.Timeout` after a read or write has already been
submitted to the operating system. A write can have transferred only part of
its message before the timeout, so reusing the stream could place a later
response after an incomplete protocol frame. Windows already retired the
stream after its direct AFD operation timed out, but the POSIX batch path did
not, which made the ownership and framing contract platform-dependent.

## Decision

When a submitted read or write operation returns the runtime timeout, both
backends call `retireExpired`: the socket records the terminal timeout state
and shuts down both directions. A later operation returns `error.Timeout`
without touching the handle. A deadline found expired before submission may
still fail without retiring the stream because no operation could have
transferred bytes.

## Alternatives

- Reuse the POSIX stream after timeout: rejected because a partial write would
  make the next response unsafe to frame.
- Retry the timed-out operation: rejected because the runtime cannot know which
  bytes were accepted by the peer.
- Close the handle immediately: rejected because close must remain owned by
  `Socket.close`, which joins all active operations first.

## Consequences

- A submitted I/O timeout is terminal and callers must close the connection;
  this is now consistent on Windows and POSIX.
- Cancellation and close retain their existing join-before-close behavior.
- Applications that need to retry after a timeout must establish a new
  connection rather than reuse the timed-out one.

## Migration / rollback

No public signature changes. Callers already receive `error.Timeout`; they must
not reuse a connection after that error. Reverting restores the unsafe POSIX
reuse behavior and should not be used for production transport.
