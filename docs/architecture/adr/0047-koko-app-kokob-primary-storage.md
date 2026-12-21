# ADR-0047 — KokoB as the koko-app primary storage

Status: Accepted

## Context

`koko-app` originally used PostgreSQL for the reference items API while
KokoWatch used KokoB for temporal shop, product and price data. That split made
the application require libpq, a second lifecycle, SQL migrations and a
database sidecar even though KokoB already provided durable revisions, object
listing and history.

## Decision

KokoB is now the primary and only runtime storage boundary of `koko-app`.
Items, shops, products, prices, health readiness and audit records use the
same KokoB client and lifecycle. Item IDs are durable monotonic sequences in
KokoB. Item mutations create item revisions whose metadata carries the action
and actor audit fields. The HTTP contracts and generated client remain
compatible.

The PostgreSQL adapter remains available to the framework and
`examples/koko-api`; it is no longer linked by `koko-app`.

## Alternatives

- Keep PostgreSQL for items: rejected because it preserves a duplicate
  lifecycle and prevents `koko-app` from exercising KokoB as a real database.
- Add an ORM or a second embedded index: rejected because it adds dependencies
  and competing ownership semantics.

## Consequences

The runtime needs only a writable `KOKOW_STORAGE_PATH` and a bearer secret.
CRUD listing currently scans bounded KokoB object pages and sorts in the
application; a future large-cardinality index must be designed in KokoB rather
than reintroducing SQL as a hidden dependency. KokoB history is immutable, so
`audit-prune` currently performs a bounded inspection and does not claim
destructive retention.

## Migration and rollback

This change starts a fresh KokoB application store. Existing PostgreSQL item
and audit rows are not deleted or automatically copied. A one-time importer
can be added later if product data migration is required. Rollback restores the
previous app binary and PostgreSQL configuration; KokoB data remains intact.
