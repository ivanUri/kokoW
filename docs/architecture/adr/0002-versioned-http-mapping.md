# ADR-0002: Versioned HTTP mapping and generated native adapters

- Status: accepted
- Date: 2026-12-18
- Scope: `src/contract`, `tools/codegen`, `tools/templates`

## Context

Koko IDL provides WebIDL data shapes and operation signatures, but it does not
define HTTP paths, methods or status semantics. The first Echo proof therefore
had to hand-write its route and JSON adapter. That is useful as a smoke test,
but it does not prove that HTTP mapping is reproducible or drift-checkable.

## Decision

KokoW owns a version-1 HTTP mapping document with explicit operation IDs,
methods, paths, success/error statuses, JSON encoding and generated type names.
`src/contract/http.zig` validates this metadata without importing runtime or
the Koko IDL compiler. `tools/codegen/http-mapping.ts` consumes the mapping and
a versioned template to generate a typed Zig route adapter. The adapter accepts
the generated Koko IDL service function as a compile-time argument, parses the
declared input, invokes the native function and serializes the declared output.

The opt-in `idl-check` build step now validates the IDL, generates the IDL
types, generates the HTTP adapter and tests the generated route over real HTTP.
The default runtime build remains free of Node and compiler dependencies.

## Alternatives considered

1. Put paths and statuses in WebIDL: rejected because it changes Koko IDL
   semantics and couples a transport projection to the IDL language.
2. Keep route adapters handwritten: rejected because mapping drift and
   reproducibility would remain untested.
3. Generate a general compiler inside KokoW: rejected because Koko IDL owns
   parsing and compiler semantics; KokoW is only an adapter.

## Consequences

Mapping version compatibility is explicit and invalid routes fail validation or
compile-time generation. Native applications can use generated typed routes
without adding a runtime dependency. The v1 generator supports deterministic
JSON operation sets; OpenAPI, TypeScript clients and additional encodings
remain separate follow-up work.

## Migration and rollback

Existing handwritten routes remain compatible. The Echo contract proof now
uses the generated adapter. To roll back, remove the opt-in mapping step and
restore the handwritten endpoint while retaining the independent IDL compiler
path; no runtime transport state or wire protocol change is required.
