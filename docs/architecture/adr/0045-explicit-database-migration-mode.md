# ADR-0045: Explicit database migration mode for production serving

Status: Superseded by ADR-0047

This historical PostgreSQL serving-policy decision is retained for migration
history. It no longer applies to `koko-app`, which uses KokoB as its runtime
storage and has no app-local SQL migration command.

## Context

The high-level database helper correctly ran migrations before a runtime began
serving, which is convenient for development. A production release needs a
separate schema job so that multiple replicas do not race migrations and a
serving process does not unexpectedly change persistent state during startup.
The existing database engine already owns pool lifecycle and ordered,
transactional migrations; this is a policy choice at the application boundary,
not a second database implementation.

## Decision

`DatabaseSetup` exposes `migrate_on_start`, defaulting to `true` for source
compatibility and development ergonomics. When it is `false`, the canonical
database lifecycle still starts and stops the pool, but the preparation hook
does not run migrations. Seed callbacks are application-owned and the sample
application only enables them when migration preparation is enabled.

At the time of this decision, `koko-app` supported an explicit `migrate`
command and `KOKOW_MIGRATE_ONLY=1`, backed by the configured PostgreSQL pool.
That app-specific behavior was later removed when ADR-0047 moved the app to
KokoB-only runtime storage.

## Alternatives

- Always migrate in the serving process: rejected because replicas can race
  and startup becomes a schema-mutating operation.
- Add a second migration engine to the app: rejected because the existing
  database contract already owns ordering, transactions and idempotence.
- Make migration disabling implicit for every environment: rejected because it
  would break the existing development and example workflow.

## Consequences

Production deployment has an explicit release step and a deterministic serving
step. A serving process started before the release migration remains live but
not ready when its schema-dependent readiness query fails. Development keeps
the one-command startup path. The new field is a public high-level API surface
with a backwards-compatible default.

## Migration / rollback

Existing `DatabaseSetup` initializers need no change. Applications adopting
release-owned migrations set `migrate_on_start = false` and run the same
ordered migration slice from their release job. Rollback of this policy is
setting the field back to `true`; schema rollback remains the responsibility of
the application's migration definitions and release procedure.
