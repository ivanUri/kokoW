# ADR-0039: CLI dev child cleanup and diagnostics

Status: Accepted

## Context

`kokow dev` already watched Zig, IDL and JSON inputs and restarted
`zig build run`, but an error while scanning or leaving the watcher could leave
the child process unmanaged. Spawn failures also surfaced without a command
context.

## Decision

Centralize dev-child startup in a small helper that emits a diagnostic when
`zig build run` cannot start. Register cleanup for the current child so watcher
errors, process termination and normal teardown kill the active child. Source
fingerprint failures are reported before being returned. Existing restart
semantics remain unchanged: the current child is synchronously killed before a
new one is spawned.

## Alternatives

- Add a second process supervisor/runtime: rejected because the CLI should
  remain a thin native developer tool.
- Ignore child cleanup and rely on the shell: rejected because orphaned local
  servers are a recurring developer-experience failure.
- Swallow scan/spawn errors: rejected because diagnostics are part of the CLI
  contract.

## Consequences

Watcher failures no longer silently abandon the child owned by `dev`, and
startup/source-scan errors identify the failing boundary. Full native
cross-platform CLI verification and child-exit monitoring remain separate
acceptance work.

## Migration / rollback

No command syntax changes. Existing `kokow dev` users receive improved cleanup
and diagnostics; reverting the helper only changes process hygiene, not the
generated project or runtime APIs.
