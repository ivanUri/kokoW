# ADR 0028: Optional same-origin OpenAPI explorer

## Context
KokoW already generates one OpenAPI document and a TypeScript SDK from the
contract mapping. Developers still need a browser-based discovery and
request workflow without duplicating API metadata.

## Decision
The web layer exposes an opt-in handler for exact documentation paths. It
borrows the generated OpenAPI bytes plus the application's pinned Swagger
UI browser assets. Neither npm nor the renderer becomes a framework
runtime dependency. The application chooses whether to register the
routes, and whether to allow read-only request execution.

The PostgreSQL example embeds assets only for the explicitly enabled
build. A second runtime opt-in permits registration on a loopback listener
outside production. Browser scripts are local, the online validator is
disabled, and the documentation page restricts network requests to the
same origin. This does not authorize product endpoint access.

## Alternatives and consequences
A separate metadata DSL would drift from generated SDKs. A custom renderer
would have to reimplement reference, schema and operation navigation. A
CDN would add a network and versioning dependency at runtime. The optional
build instead embeds a checked-in-lockfile distribution and license/notice;
its executable is larger, but default builds are unchanged.

## Rollback
Disable the runtime flag or build without the option. Contract generation
and existing routes remain unchanged, and deployed applications that never
mount the handler are unaffected.
