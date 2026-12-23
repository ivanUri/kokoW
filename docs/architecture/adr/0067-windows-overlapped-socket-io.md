# ADR-0067: Wait on and cancel Windows socket operations directly

## Status

Accepted. Supersedes the deadline guard in ADR-0027.

## Context

On Windows, the guard from ADR-0027 shut the socket down when a deadline
expired. That sends a FIN but does not complete a receive that is already
pending. The read only returned once the peer closed its side, so a peer that
never did held its connection thread forever. With the default configuration,
200 such half-open peers stopped the server from answering, despite the request
deadline. `Socket.cancel`, `Socket.close` and drain used the same shutdown.

The two tests that showed this were skipped on Windows. Server-level tests
passed because their peers close when they receive the FIN.

## Decision

`runtime/socket_windows.zig` issues AFD receive and send requests itself, each
with its own event. The calling thread waits on the event until the deadline
and then calls `NtCancelIoFileEx`, waiting for completion before it returns.
`Socket.cancel` and `Socket.close` shut the socket down and then cancel every
pending request on the handle. Submitted I/O timeouts are terminal on both
backends; the shared rule is recorded in ADR-0071.

## Alternatives

- Keep the guard and have it cancel I/O: Zig 0.17.1 treats a canceled status
  in its Windows read and write paths as `unreachable`.
- Close the handle from the guard: the handle can be reused while the owner
  still refers to it.

## Consequences

- Read and write deadlines, cancellation and drain interrupt pending
  operations on Windows. The previously skipped tests run there; ADR-0071
  makes post-submission timeout retirement consistent on POSIX as well.
- No guard thread is created per bounded operation.
- The runtime depends on the AFD control codes and structures exposed by Zig's
  standard library. A toolchain update must be checked against the socket
  tests.
- On Windows these operations no longer go through `std.Io`, so canceling an
  `std.Io` task does not interrupt them. `Socket.cancel` does.

## Migration / rollback

No public signature or wire behaviour changes. Reverting restores the unbounded
reads described above, so Windows should not be declared supported on that
revision.
