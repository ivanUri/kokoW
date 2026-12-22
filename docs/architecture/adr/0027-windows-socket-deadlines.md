# ADR 0027: Bounded socket deadlines on Zig 0.17.1 Windows

## Status
Superseded by [ADR-0067](0067-windows-overlapped-socket-io.md): the guard did
not interrupt a pending receive.

## Context
The Windows threaded I/O backend returns ConcurrencyUnavailable when TCP
read/write operations are submitted to a timed batch. A configured deadline
made the HTTP demo fail before it could read a request.

## Decision
Keep native timed operations on POSIX, explicitly canceling the batch on
return so pending work cannot outlive operation buffers. On Windows a
deadline guard waits for completion or the monotonic deadline. On expiry
it shuts down the connected stream, marks it unusable and reports Timeout.
The I/O caller joins the guard before releasing the socket operation.
Without available guard resources, fail before doing unbounded I/O.

## Alternative and consequences
Ignoring timeouts would accept traffic but remove an intentional resource
boundary. Replacing the platform I/O backend is a larger change. The guard
introduces at most one temporary thread per active read or write on Windows.
The server bounds active operations through its workers, not its queued
connection count. Application-owned upgraded connections retain their
existing ownership contracts. A supervisor still bounds arbitrary handler
or external library behavior.

## Rollback
No public signatures or wire contracts change. Reverting the guard restores
the standard-library behavior (timed Windows sockets are unavailable);
do not declare Windows deployment supported on that revision.
