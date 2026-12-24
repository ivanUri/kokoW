# ADR-0074: Park idle connections outside the connection threads

## Status

Accepted. Addresses what ADR-0065 left unsolved and ADR-0066 named as the next
step.

## Context

A connection held a connection thread while it waited for a request, including
between keep-alive requests. With the default 128 threads and 64 queued tasks,
200 silent connections stopped a server from answering until their deadlines
passed, and they could be reopened at once.

## Decision

- `src/runtime/parker.zig` watches waiting connections on one thread: epoll on
  Linux; on Windows an I/O completion port with a zero-byte AFD receive per
  connection, which consumes nothing.
- A connection is parked after accept and after each keep-alive response, and
  is submitted to the pool when it becomes readable. A connection with bytes
  already in its read buffer is not parked.
- `Options.max_idle_connections` (default 4096) bounds parked connections. When
  parking is refused (limit reached, `0`, or unsupported target), the
  connection takes the earlier path and holds a thread while it waits.
- A parked connection that stays silent for `request_timeout_ms` is closed.
- A readable connection that finds the queue full stays parked and is offered
  again, so it is delayed instead of rejected.
- Drain keeps the pool open until no connection is parked, within
  `shutdown_timeout_ms`, then cancels what remains.

## Alternatives

- More connection threads: raises the limit only by the number added, at the
  cost of a thread for every silent peer.
- A fully asynchronous runtime: changes handler and I/O contracts.
- Sizing the listen backlog from the parking limit: rejected. On Linux it cut
  measured throughput to about a third, for an unexplained reason, and it did
  not reduce failures on Windows. The backlog stays as in ADR-0073.

## Consequences

- Silent and idle keep-alive connections cost a socket and about 20 KiB of
  buffers, not a thread.
- A peer that has sent part of a request still holds a thread until the
  deadline. A reverse proxy that buffers requests removes this exposure.
- A request may now take up to `request_timeout_ms` to begin and the same again
  to arrive.
- macOS and other targets behave as before.
- Each keep-alive request passes through one more thread.

## Migration / rollback

No application change is required. Set `max_idle_connections = 0` to restore
the earlier behaviour.
