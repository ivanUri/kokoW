# ADR-0065: Bound request reception with one deadline and default socket I/O timeouts

## Status

Accepted

## Context

The request timeout was applied to each socket read separately, so a peer
sending one byte just inside the timeout held a worker indefinitely. With a
5 second timeout, four such peers stopped a four-worker server from answering
for as long as they kept sending. Timeouts also defaulted to `null`, which let
a silent peer hold a worker forever.

## Decision

For runtime-owned connections, `request_timeout_ms` is turned into one absolute
deadline when a worker starts waiting for a request, and every read of the head
and body shares it. The deadline is disarmed once the body is complete, so an
upgraded session keeps the per-operation timeout. `Socket` owns the deadline
state; `Connection` forwards arm and disarm.

`Options.request_timeout_ms`, `Options.write_timeout_ms`,
`Config.read_timeout_ms` and `Config.write_timeout_ms` default to 10000 ms.
`null` still removes the bound, explicitly.

## Alternatives

- Keep per-operation timeouts and add a minimum transfer rate: more policy for
  the same guarantee.
- Park idle connections outside the worker pool: needed to remove idle
  occupancy (see below), but it changes the concurrency model.

## Consequences

- A request, including a large upload, must arrive within the timeout.
  Applications accepting slow uploads must raise it.
- Code that relied on the `null` default now has a 10 second bound on socket
  operations, on the request deadline passed to handlers, and on the time
  before the response write starts. Upgraded WebSocket sessions are dropped
  after 10 seconds without inbound data unless the timeout is raised or removed.
- On Windows each bounded read or write starts a guard thread (ADR-0027), which
  now applies to default configurations. The cost has not been measured.
- Callers of `handleConnectionWithIo` own their reader and its deadlines.

## Not solved

A worker still blocks while it waits for a connection to send its request.
Peers that stay silent occupy all workers for up to the timeout, and can do so
again by reconnecting. Removing that requires waiting for readiness outside the
worker pool. Write timeouts also remain per operation.

## Migration / rollback

To restore unbounded I/O, set the four options to `null`. Reverting this change
restores per-operation request timeouts.
