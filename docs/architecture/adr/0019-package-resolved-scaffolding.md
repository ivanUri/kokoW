# ADR-0019: Package-resolved contract scaffolding

## Context
A generated project could export artifacts only when it knew a local framework
checkout, and the fullstack template manually duplicated the health contract.

## Decision
Resolve build-time scripts from the Zig framework package and pin the host
Koko-IDL compiler in the template manifest. Cache the generated IDL contract
and mapping as Zig build outputs and compile them in the API/fullstack routes.
The explicit generate command publishes the four artifacts. The fullstack
frontend uses the generated SDK. Minimal native builds do not invoke codegen.
Keep Node out of native runtime linking.

## Alternatives
Embedding a standalone IDL parser or requiring a sibling checkout duplicates
compiler ownership or prevents remote package use.

## Consequences
API/fullstack builds require Zig and Node as build-time tools. Generated
projects retain the framework's pinned dependency, with an explicit local
override. The CLI smoke verifies local and package-resolved paths.

## Migration and rollback
Regenerate new projects or migrate existing build scripts and manifests
together. Existing manually written routes do not need to change.

## Status
Accepted.
