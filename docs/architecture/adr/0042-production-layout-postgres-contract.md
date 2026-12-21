# ADR-0042 — PostgreSQL and versioned items in the production layout

Status: Superseded by ADR-0047

This historical app-layout decision is retained for migration history. The
current `koko-app` runtime storage decision is defined by ADR-0047.

## Context

`koko-app` had the production folder layout with placeholder database and
items routes. Its HTTP documentation was a static string. The scaffold needs
usable lifecycle, authentication and generated-client evidence.

## Decision

The repository app owns one libpq driver, a KokoW database pool and the
ordered SQL migrations. The composition root owns all service lifetimes.
An explicitly provisioned bearer controls access to the operator API.
The app's IDL and HTTP mapping produce the native adapter, OpenAPI and SDK.
The app applies bounded page and filter policy in its items module. The
versioned collection uses `/v1/items` with a compatibility collection read
at `/items`. Both paths use the same authorization policy.
Successful mutations write actor, action, item ID and time in the same SQL
statement. An explicit maintenance command removes one bounded batch of
expired audit entries using the operator-selected retention window.

## Alternatives

Embedding database setup in core would add a driver dependency to all
applications. Copying the complete PostgreSQL example would couple the starter
to that example's owner, replay and release policies.

## Consequences

Building this app requires libpq development files. Only a configured database
enters its lifecycle. Development seed is explicit. The app is an operator API
for a dedicated database. Multi-tenant authorization remains product-specific.

## Migration and rollback

Use a separate database for this app because its migration ledger differs
from the example's ledger. Restore the earlier app revision to roll back the
code. The new migration adds an independent table and requires an explicit
operator decision for removing persisted data.
