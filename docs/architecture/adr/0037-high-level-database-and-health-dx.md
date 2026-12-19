# ADR-0037: High-level database lifecycle and health probe helpers

Status: Accepted

## Context

The database engine already provided bounded pooling, lifecycle hooks and
ordered migrations, while the runtime already owned health state transitions.
High-level applications still had to wire those contracts manually, including
the ordering between database startup, migration, seed and serving traffic.

## Decision

Expose the following stable-root helpers:

- `installDatabase(app, setup)` installs an application-owned database as a
  typed service, starts/stops it through the canonical lifecycle, then runs
  ordered migrations and an optional seed callback before serving.
- `mountHealthProbes(app, state)` registers `/live` and `/ready`, provides the
  same state to handlers, and passes it to the runtime so startup, drain and
  shutdown transitions are reflected by those endpoints.
- `Application.withHealthState(state)` stores the borrowed state contract and
  enables the runtime health option during `Application.run`.

The database, migration, seed and health-state owners remain application-owned;
KokoW only borrows them for the runtime lifetime. The implementation reuses
`Database.install`, `Database.migrate` and `runtime.health` rather than adding
parallel pools, lifecycle engines or probe state machines.

## Alternatives

- Make database and health routes implicit: rejected because applications
  need explicit ownership and production exposure policy.
- Import integrations or observability into `core`: rejected because optional
  adapters must remain outside core dependency edges.
- Run migrations in `Database.start`: rejected because the generic database
  engine must not decide application migration/seed policy.

## Consequences

The common high-level setup is compact and deterministic: pool startup,
migration/seed and readiness happen in lifecycle order. A failed preparation
hook rolls back already-started resources through the existing lifecycle
contract. Health routes are explicit and disabled unless mounted.

## Migration / rollback

Existing low-level wiring remains source-compatible. Applications may adopt
the helpers incrementally. Removing the helper calls removes only route and
lifecycle registration; no database schema or persisted data is changed.
