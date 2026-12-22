# ADR-0069: New projects take the latest dependencies

## Status

Accepted. Replaces the fixed revision described in ADR-0019.

## Context

The CLI carried one framework commit and hash. It fell behind after every
change, so new projects kept defects that were already fixed.

## Decision

`kokow new` runs `zig fetch --save` for KokoW. Zig writes the resolved commit
and its hash into the new project's `build.zig.zon`. If the fetch fails, the
directory the command created is removed.

The Koko-IDL compiler stays at a fixed revision in the templates. Its current
`main` generates `[]const u16` for `DOMString`, which the HTTP mapping and the
starter handlers do not accept. ADR-0070 resolves this.

## Alternatives

- Update the pinned commit after each change: the step that was being missed.
- Depend on a branch without a hash: Zig does not allow it.

## Consequences

- Creating a project needs network access every time, except with
  `--framework-path`.
- Two projects created on different days can use different revisions; each
  stays on its own.
- Templates embedded in an older CLI build against newer framework code, so a
  breaking API change can break creation from that CLI.
- A commit pushed to `main` reaches new projects immediately.

## Migration / rollback

Existing projects are unchanged. Reverting restores the fixed revision.
