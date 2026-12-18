# ADR-0014 - Optional PostgreSQL libpq adapter

- Status: Accepted
- Date: 2026-12-19
- Scope: `src/integrations/postgres.zig`, `examples/database-api`

## Context

The vendor-neutral database engine needs one concrete adapter and an end-to-end
consumer. PostgreSQL is installed on the development machine and provides the
stable `libpq` C client, but adding it to KokoW's default module would violate
the dependency-light and optional-integration boundaries.

## Decision

Implement `integrations.postgres.Postgres` against libpq and expose it only
through an application build. The example build uses Zig 0.17 `addTranslateC`
for `libpq-fe.h`, links `libpq`, takes a libpq connection string from
`DATABASE_URL` or the command line, installs the generic `Database` service,
runs migrations and serves curl CRUD endpoints.

The adapter maps text, integer, unsigned, float, boolean, byte and null values
to libpq parameters, copies result rows into KokoW-owned result arenas, and
implements transaction and migration journal callbacks. Connection failures
are returned as stable `ConnectionFailed` errors without exposing libpq text.

## Alternatives rejected

- Bundling libpq into the root package: would require PostgreSQL client files on
  every KokoW consumer and make other database choices harder.
- Shelling out to `psql`: cannot provide safe per-request pool ownership,
  transaction lifetime or cancellation semantics.
- Reimplementing the PostgreSQL wire protocol in this batch: unnecessary while
  the supported machine already provides libpq and would duplicate mature
  client behavior.

## Consequences

- `examples/database-api` is a real PostgreSQL consumer and can be exercised by
  curl once `DATABASE_URL`/pgpass is configured.
- The default KokoW build remains free of C headers and libpq linkage.
- The adapter uses synchronous libpq calls; pool width bounds concurrent DB work.
- TLS, secret rotation, retry budgets, reconnect health policy and backup/
  recovery remain production integration work.

## Migration and rollback

Applications can copy the example build/link setup or package the adapter in a
separate integration module. Removing the optional adapter leaves the generic
database engine and all existing HTTP applications unchanged.
