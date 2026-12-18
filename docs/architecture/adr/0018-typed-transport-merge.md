# ADR-0018: Typed transport merge

## Context

Path and query metadata must become part of the same IDL input as JSON
body fields, without permitting the body to spoof transport-owned fields.
An optional query value may be absent, and OpenAPI paths must retain
multiple HTTP methods.

## Decision

Keep IDL as the type owner. The version-1 HTTP adapter passes named
transport strings to `parseJsonWithTransport`, which rejects collisions
before decoding the combined object into the generated input type.
Missing required path values fail with the normal structured error;
absent optional query values are null (distinct from the empty string). OpenAPI normalizes path
parameters and merges distinct methods. SDKs check unsuccessful HTTP
status before applying bodyless response behavior.

## Alternatives

Assigning fields after JSON decoding cannot satisfy required transport
fields during decoding and can silently overwrite untrusted data.
A second framework-owned request struct duplicates IDL.

## Consequences

Transport values are strings; coercion to other IDL types remains a
future explicit policy. The decoded value owns its allocations, including
transport strings. Existing body-only adapters remain compatible.
Compile and invoke the generated GET/POST fixture in the IDL test gate.

## Migration and rollback

Mappings without transport fields remain unchanged. Regenerate artifacts
after upgrading. Roll back the adapter and generator together.

## Status

Accepted.
