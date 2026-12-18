# ADR-0004: Deterministic multi-operation HTTP mappings

- Status: accepted
- Date: 2026-12-18
- Scope: `tools/codegen`, generated contract adapters

## Context

Version 1 initially generated one operation per adapter. That proved typed
binding, but a real contract needs a stable operation set and route order. A
generator that silently chooses or reorders handlers would make route ownership
and drift detection ambiguous.

## Decision

An HTTP mapping lists operations in deterministic source order. Each operation
declares its route operation ID and its Koko IDL operation name. The generator
emits one typed adapter per operation and a `routes(.{ ... })` function whose
tuple positions match the mapping order. Each tuple element is checked against
the generated `Interface.operation` function type at compile time. A
single-operation compatibility `route(native)` function remains available.

## Alternatives considered

1. Generate an untyped handler map: rejected because a typo could bind a
   handler to the wrong operation without a compile-time failure.
2. Sort operations alphabetically: rejected because mapping order is part of
   the generated contract and source order is easier to review and reproduce.
3. Generate one file per operation only: rejected because applications need a
   single immutable route set to pass to `App.init`.

## Consequences

Multi-operation route generation is deterministic and typed. Duplicate route
and operation IDs remain rejected by mapping validation. The v1 JSON adapter
still supports JSON request bodies only; OpenAPI and TypeScript artifacts are
separate follow-up outputs.

## Migration and rollback

Existing single-operation generated modules keep `route(native)`. Applications
can migrate to `routes(.{ ... })` when adding operations. Rollback only requires
using the compatibility function or reverting the mapping entry; runtime and
Koko IDL ownership are unchanged.
