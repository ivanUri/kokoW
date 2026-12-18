# ADR-0015 - Process-first dotenv configuration

- Status: Accepted
- Date: 2026-12-19
- Scope: `src/core/env.zig`, application startup configuration

## Context

Applications need a repeatable local-development configuration path without
adding a dotenv package or coupling KokoW to a deployment platform. Process
variables must remain the authoritative source in containers and CI, while a
local `.env` file should be convenient for examples.

## Decision

Add `env.Environment` to the core public API. It copies the process environment
into an owned map, optionally reads `.env` from the current working directory,
and fills only keys that are missing from the process environment. The parser
supports comments, `export KEY=value`, quoted values and a 64 KiB file bound.
The loader never mutates the process environment and treats a missing `.env` as
normal.

## Alternatives rejected

- Adding a third-party dotenv dependency: unnecessary for the small format and
  would violate the dependency-light default build.
- Mutating the process environment: global mutation creates hidden ordering and
  test isolation problems.
- Letting `.env` override process variables: unsafe for deployment secrets and
  container configuration.

## Consequences

Applications can share one startup configuration contract and commit safe
`.env.example` files. Secret storage, redaction, rotation and deployment
policy remain application/deployment responsibilities.

## Migration and rollback

Existing applications continue to read `std.process.Init.minimal.environ`
directly. They can adopt `w.env.Environment.loadDefault`; removing the loader
does not affect HTTP, runtime or database modules.
