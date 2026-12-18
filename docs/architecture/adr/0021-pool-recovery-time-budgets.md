# ADR-0021: Idle connection recovery and database time budgets

## Context
Lazy pool growth performed a potentially blocking connection handshake
under the same lock needed to release existing leases. A canceled caller
could take an idle lease, and an IO handle without a timeout accidentally
enabled indefinite waiting. Dead PostgreSQL handles could be reused forever.

## Decision
Reserve a slot under the pool mutex, then connect outside the lock, with
only one new connection in flight. A busy reserved slot blocks database
stop. Recheck cancellation and deadline after a synchronous connect.
An optional Driver.is_healthy callback validates an idle connection before
a lease; retire unhealthy handles and connect a replacement when needed.
Never replay SQL or reconnect inside an active transaction automatically.

The PostgreSQL driver offers opt-in connect, statement and lock timeouts.
The Koko API opts in to 5-second connect and statement budgets, and a
2-second lock budget; acquisition consults the request deadline and
cancellation.

## Alternatives
Holding the lock during network operations serializes all release and
acquire paths. Retrying commands automatically risks double writes or
silently losing a transaction. Rewriting libpq for fully asynchronous
cancellation is a separate transport project.

## Consequences
Existing drivers may omit health checks. The connection callback can remain
synchronous; cancellation cannot interrupt an in-progress network dial or
libpq wire read, and statement timeout is enforced by PostgreSQL only.
Detected bad or non-idle PostgreSQL connections are retired on the next
lease. Unit tests cover lock exclusion, cancellation, bounds and retirement;
the isolated database smoke terminates tagged backend sessions and verifies
health recovers.

## Migration and rollback
No changes required for existing drivers; the callback and timeout options
are optional. Stop/drain remains an explicit lifecycle boundary. Revert
the new example options together with the driver API if rolling back.

## Status
Accepted.
