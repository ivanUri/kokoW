# ADR-0046: KokoWatch temporal storage ownership

## Context

KokoWatch needs durable product, variant, price and collection history. The
application already has a PostgreSQL integration for the reference CRUD sample,
but price observations are append-oriented temporal data and must not be
silently mixed with that sample's relational ownership.

## Decision

KokoWatch uses the pinned KokoB `Store` as the primary storage boundary for
watch data. `koko-app/src/infrastructure/storage/kokob/client.zig` owns the
store lifecycle and `repository.zig` maps domain records to single-component
logical keys. KokoB revisions retain payload and metadata, so a record's head,
history and snapshot operations remain available without a second database
engine. The application configures the root through `KOKOW_STORAGE_PATH`.

The existing PostgreSQL adapter remains available for the pre-existing items
reference API and its migration/audit lifecycle. It is not the source of truth
for KokoWatch observations. A future migration of the reference example must
be explicit and cannot make PostgreSQL a hidden dependency of KokoB.

## Alternatives

- Put all watch data in PostgreSQL: rejected because it duplicates the KokoB
  temporal storage capability and changes the existing example's ownership.
- Add an ORM or a second embedded store: rejected because it increases runtime
  dependencies and creates competing lifecycle/retention semantics.

## Consequences

The KokoB directory must be persisted and writable by the runtime identity in
deployment. Docker provisions `/var/lib/kokowatch` and Compose mounts it as a
named volume. KokoB's current public API gives us durable revisions and
history; compaction policy, backup/restore certification and production
retention still require deployment-specific verification.

The Shopee adapter currently normalizes permitted URLs and deliberately returns
`LiveShopeeSourcePermissionRequired` for live collection. It does not bypass
CAPTCHA, access controls or invent observations.

## Migration and rollback

This is application-local and leaves KokoW core unchanged. Rollback removes
the KokoWatch composition and the KokoB dependency while preserving the
PostgreSQL example. Existing KokoB data is not deleted by application rollback.
