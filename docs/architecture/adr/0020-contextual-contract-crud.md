# ADR-0020: Contextual contract-first database routes

## Context
Pure generated adapters accept the IDL signature but cannot access request
services, cancellation or the request allocator. The PostgreSQL example
had independently written JSON and routes, so SDK types did not exercise
the same API as the native server.

## Decision
Version-one mappings may opt in with contextual: true. The generated route
validates its input and output types against the pinned IDL operation,
invokes a typed value handler with the request Context and delegates errors
to an application-owned error mapper. Keep pure adapters compatible.
The HTTP mapping owns path/query/body projection; the IDL compiler owns
data and operation signatures. OpenAPI and the SDK support named array
response types and documented additional error statuses. The example uses
this generated route surface, adds PATCH and retains the existing list
array shape, numeric IDs (bounded to JavaScript safe integers), and 204
delete semantics.

## Alternatives
Passing a global database pointer to pure handlers hides ownership and
makes testing or concurrency unsafe. Returning raw JSON from contextual
handlers loses the generated output type guarantee.

## Consequences
The request arena owns copied DB results until serialization completes.
Repositories use parameterized libpq calls, while application handlers
translate errors to stable envelopes without leaking SQL or credentials.
Zig and Node are build-time requirements for this example; only libpq
is a native runtime dependency. Real PostgreSQL CI uses a disposable
service and covers generated SDK CRUD, negative cases and restart.

## Migration and rollback
Pure mappings require no changes. Existing Koko API routes keep their URLs,
and JSON errors now have a structured envelope; new PATCH is additive.
Revert the example and generator changes together to roll back.

## Status
Accepted.
