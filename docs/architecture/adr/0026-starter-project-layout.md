# ADR 0026: One starter layout and template owner

## Context
Scaffolded apps previously mixed process startup, routing and tests in one
file. Two identical template directories also created a risk of drift.

## Decision
The CLI owns the single embedded starter source tree. The codegen owner
keeps its standalone adapter template under `tools/templates`. Generated
apps share startup, config, app composition, routes and test boundaries.
Contract inputs remain separate from generated artifacts and the optional
frontend consumes the generated client.

## Alternatives and consequences
A filesystem or network template loader would make the executable depend
on more than its installed binary. Shipping duplicate source copies would
keep paths stable but need a synchronization gate. Embedding one source
keeps `new` self-contained; changing templates requires rebuilding the CLI.

## Migration and rollback
Only newly generated projects receive the layout. Existing apps, project
build commands and framework runtime modules are not relocated. To revert
the scaffold, rebuild the CLI at the previous revision.
