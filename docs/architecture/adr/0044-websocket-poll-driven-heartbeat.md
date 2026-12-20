# ADR-0044 — Poll-driven WebSocket heartbeat

Status: Accepted

## Context

The optional adapter exposes `tick` and retains the pinned codec's bounded
output queue. Its public API had no way to enable the codec heartbeat.

## Decision

Expose `Session.enableHeartbeat` for a serialized poll-driven transport owner.
The owner supplies a monotonic clock, calls `tick` even during idle periods,
and acknowledges partial writes. The existing codec owns matching pong
payloads, timeout state and queued-write backpressure. The blocking
`serve` adapter rejects enabled heartbeat because its reader can wait for
input without a scheduled wakeup.

## Alternatives

An internal heartbeat thread would introduce a second owner for borrowed
buffers and sockets. Duplicating the driver state would change protocol
ownership.

## Consequences

Integrators with a polling I/O owner can enable and verify heartbeat.
Reconnect, resubscription and application event policy belong to the client
and application.

## Migration and rollback

Sessions retain their existing defaults. Removing the opt-in restores their
prior behavior and requires no transport or codec migration.
