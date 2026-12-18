# ADR-0017: Contract transport binding

## Context

HTTP path and query parameters belong to the transport mapping, while Koko-IDL
owns native operation signatures. A generated adapter must not silently drop
transport values or add a second request model owned by the framework.

## Decision

Version-1 mappings may declare `native_input_fields`, mapping each declared
path/query parameter to a field on the Koko-IDL request value. The generated
adapter reads route values from `Context.param`, query values from
`Context.query`, reports a missing path value as `400`, and passes the resulting
request value to the native operation. OpenAPI and TypeScript generation
continues to expose transport parameters independently of the native adapter.

Mappings with transport parameters must provide this explicit mapping; the
generator rejects incomplete metadata at build time.

## Alternatives

An untyped `Context` bag would hide schema drift. A framework-owned wrapper
would duplicate Koko-IDL semantics and add runtime conversion overhead.

## Consequences

Transport binding is deterministic and visible in generated code. Applications
must keep mapping names aligned with their IDL request fields, and future
non-string parameter coercions need an explicit schema extension.

## Migration and rollback

Existing mappings without path/query parameters are unchanged. If the mapping
version changes, add a new adapter version and retain version-1 generation
until consumers migrate.

## Status

Accepted.
