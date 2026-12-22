# ADR-0052 - Native CLI workflows and bounded source scaffolds

- Status: Accepted
- Date: 2026-12-22
- Scope: `tools/cli/src/main.zig`, `docs/CLI.md`

## Context

The native CLI already delegated build, test, generation and development watch
work to Zig, but its common workflow lacked explicit `run`, `check` and
`doctor` commands. It also had no small, reviewable way to create a route or
other canonical source leaf.

## Decision

Add `run` as a `zig build run` delegate, `check` as the project test plus the
existing repository architecture check when present, and `doctor` as a build
manifest/toolchain diagnostic. Add `generate route|module|middleware|service
<name>` to create one source file under the canonical `src/` subtree.

Generators validate symbols, refuse to overwrite files and never mutate the
application composition root. They emit plain source with no runtime registry,
reflection or package-manager behavior. The generated route uses the
high-level `Context` response helper; registration remains explicit.

## Alternatives

- Replace Zig build with a custom project/build system: rejected because it
  would duplicate native tooling and create a second source of truth.
- Generate and automatically mutate the user's composition root: rejected
  because hidden edits are difficult to review and can destroy ownership.
- Add a dependency manager: rejected because dependency resolution remains
  Zig's responsibility.

## Consequences

The first project workflow is discoverable from `kokow --help`; checks remain
deterministic and use existing project commands. `check` may invoke Node only
when the repository's own architecture script exists; the native runtime and
generated applications do not depend on Node to serve traffic.

## Migration and rollback

Existing CLI commands and templates remain compatible. The new commands are
additive and can be removed without changing generated application runtime
code.

