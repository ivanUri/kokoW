# ADR-0001: Canonical subsystem layout

- Status: accepted
- Date: 2026-12-18
- Reference: commit `8840411`

## Context

KokoW had application dispatch, HTTP values, routing, middleware, service
lookup and transport adaptation in root-level Zig files. That shape made
dependency ownership implicit and encouraged feature work before subsystem
contracts were stable.

## Decision

Use the paths and dependency rules in `STRUCTURE.md` and
`MODULE_MATRIX.json` as the canonical architecture. Root `src/root.zig` is a
public compatibility facade only. Runtime receives a `Dispatcher` interface;
application composition remains outside runtime. Legacy implementation files
are removed after each migration, never maintained as copies.

## Alternatives considered

1. Keep root files and add folders as wrappers: rejected because it preserves
   duplicate ownership and hides dependency cycles.
2. Make runtime import `App`: rejected because transport would own application
   composition and prevent alternate dispatchers.
3. Introduce all deferred features during migration: rejected because it would
   make architecture verification indistinguishable from feature risk.

## Consequences

Public imports through `kokow` remain stable. Internal imports must use the
canonical subsystem entry points. Optional contract/security/web/integration
modules can compile without becoming core runtime dependencies. Future changes
to a boundary require a new ADR and updates to the matrix and migration
report.

## Migration and rollback

The migration is reversible by restoring the removed files from Git history,
but the supported forward path is the canonical tree. The architecture CI
gate prevents reintroducing the legacy implementation paths.
