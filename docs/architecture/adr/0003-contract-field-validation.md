# ADR-0003: Mapping-owned field validation and structured request errors

- Status: accepted
- Date: 2026-12-18
- Scope: `src/contract/http.zig` and generated JSON adapters

## Context

Koko IDL preserves dictionary and argument semantics in generated Zig types,
but the HTTP boundary needs a stable policy for required fields, mapping-owned
defaults, optional values and client-visible validation failures. A raw JSON
parser error is not a durable HTTP contract and can expose implementation
details.

## Decision

Version-1 HTTP operations declare `request_fields`. Each field identifies its
JSON name, whether it is required and an optional JSON-encoded default. The
KokoW adapter validates the object, inserts mapping defaults into a normalized
JSON value, and then invokes the generated typed parser. Optional fields with
no supplied value use an explicit `null` default when the generated type needs
one.

Generated adapters map failures to a stable JSON envelope:
`{"error":{"code":"...","message":"..."}}`. Required, unknown, invalid
and malformed JSON inputs receive distinct codes and HTTP 400. KokoW owns this
HTTP error projection; Koko IDL semantics and generated type definitions are
unchanged.

## Alternatives considered

1. Depend only on Zig struct defaults: rejected because generated optional
   fields do not consistently carry HTTP mapping defaults and the wire error
   contract would remain unspecified.
2. Return plain text parser errors: rejected because clients need stable codes
   and parser details must not cross the HTTP boundary.
3. Add validation annotations to WebIDL: rejected because HTTP projection is
   outside Koko IDL ownership.

## Consequences

The adapter performs a bounded normalization allocation before typed parsing;
the request arena and response allocator own those temporary values. Mapping
defaults are deterministic and are tested through the generated Echo route.
Unknown fields are rejected by the typed contract, while unsupported future
validation features remain explicit rather than silently accepted.

## Migration and rollback

Existing mappings with no `request_fields` remain valid and retain the typed
parser behavior. Applications can adopt field rules incrementally. Rollback
can remove the field metadata and generated normalization helper without
changing runtime transport or route ownership.
