# ADR-0016: Native CLI and embedded templates

## Context

Developer workflow needs project creation and repeatable build/test/generate
commands without putting a scripting runtime in native applications.

## Decision

`tools/cli` is a Zig executable installed by `build.zig`. It embeds the
versioned templates under `tools/templates/project`, refuses overwrites, and
delegates project compilation to Zig. Templates include a real `generate`
step that writes native, OpenAPI and TypeScript artifacts. `dev` owns a child
process and polls source, IDL and mapping inputs for restart. Contract
generators remain build-time adapters and the pinned Koko-IDL compiler remains
lazy.

## Consequences

The CLI works with the host Zig process on Windows, Linux and macOS and has no
Python runtime dependency. File watching is deliberately bounded polling so
it does not add an OS-specific watcher dependency. A generated project uses
the pinned remote framework by default; local generator execution uses the
portable relative path produced by `--framework-path`.

## Migration and rollback

The existing low-level examples and root build remain usable. Removing the
CLI install step leaves framework consumers unaffected.

## Status

Accepted.
