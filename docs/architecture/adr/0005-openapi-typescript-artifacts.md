# ADR-0005: Deterministic OpenAPI and TypeScript artifacts

- Status: accepted
- Date: 2026-12-18
- Scope: `tools/codegen`, `packages/client-ts`

## Context

The version-1 HTTP mapping now has a stable, ordered operation set and typed
native adapters. Consumers also need a machine-readable API description and a
small client without adding JavaScript or OpenAPI dependencies to the Zig
runtime.

## Decision

Generate OpenAPI 3.1 JSON and a fetch-based TypeScript client directly from the
same mapping document. The generator preserves operation order, derives request
and response schemas from declared fields, and emits the structured error
envelope used by the native adapter. Committed artifacts are checked by a
deterministic drift command; a fake-fetch compatibility check exercises each
generated operation and verifies method/path mapping.

The generated package is optional tooling under `packages/client-ts`. It is
not imported by `src/` and does not enter the native runtime or Koko IDL
compiler.

## Alternatives considered

1. Hand-write OpenAPI and client files: rejected because they can drift from
   the versioned mapping.
2. Add an OpenAPI or TypeScript runtime dependency to Zig: rejected because
   contract tooling is intentionally outside the native runtime.
3. Generate clients from Koko IDL alone: rejected because HTTP paths, methods,
   status codes and JSON field policy belong to KokoW's mapping layer.

## Consequences

OpenAPI and TypeScript artifacts are reproducible and can be consumed without
changing server ownership. The current client is intentionally small: it
supports JSON request/response operations and exposes HTTP failures through a
stable error class. Additional encodings and frontend framework integration
remain separate decisions.

## Migration and rollback

Existing native applications are unchanged. Consumers can regenerate or omit
`packages/client-ts`; rollback is limited to removing the generated package
and its CI checks, while the versioned native mapping remains valid.
