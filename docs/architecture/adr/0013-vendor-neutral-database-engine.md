# ADR-0013 - Vendor-neutral database engine

- Status: Accepted
- Date: 2026-12-19
- Scope: `src/integrations/database.zig`, `src/integrations/root.zig`, `src/root.zig`

## Context

The repository had only a generic lifecycle descriptor. Production applications
need database connection ownership, pooling, transactions, migrations and DI,
but KokoW must remain buildable without a native PostgreSQL/MySQL/SQLite/Mongo
dependency and must not move business persistence into the core runtime.

## Decision

Add a vendor-neutral `database.Database` facade and `database.Driver` callback
contract. `Database` owns bounded pool metadata and leases, validates query
size/parameter limits, owns query results through an arena, maps driver failures
to stable operation errors, and exposes transaction and migration orchestration.
`Database.install(&builder)` registers the database as a typed service and adds
a lifecycle hook so `Runtime.start/shutdown` controls connection start/stop.

Migration persistence is delegated to driver callbacks for reading and recording
the current version. This avoids imposing one SQL dialect while keeping the
framework's ordering and idempotency rules deterministic.

## Alternatives rejected

- Bundling one SQL client: would make the default framework platform- and
  vendor-dependent.
- A repository/ORM in core: would couple business schema and query semantics to
  framework ownership and prevent non-SQL adapters.
- Shelling out to `psql`/`sqlite3`: unsafe for production lifecycle, portability
  and cancellation, and unsuitable for concurrent request dispatch.

## Consequences

- PostgreSQL, MySQL, SQLite, Mongo-like and test drivers can share the same
  application-facing pool/transaction API.
- Concrete drivers remain separate packages and own authentication, dialect,
  wire cancellation, retry budgets, TLS and connection health policy.
- The framework does not claim a real vendor adapter, backup/recovery tooling or
  migration-table SQL until an adapter supplies those contracts.
- Applications must stop the Runtime before deinitializing the Database.

## Migration and rollback

Existing applications are unchanged. They can continue using typed services or
application-owned stores. To adopt the engine, construct a driver, initialize
`Database`, call `install` before `Builder.build`, and use `Context.service`.
Rollback is removing that installation and returning to the previous service;
the core HTTP/runtime dependency graph is unaffected.
