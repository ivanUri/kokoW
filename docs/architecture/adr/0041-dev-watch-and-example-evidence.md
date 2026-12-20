# ADR-0041 — Development process ownership and current example evidence

Status: Accepted

## Context

The watcher started a Zig build process that could leave a server descendant
running during reload. Contract artifacts could lag behind the running app.
The static minimal and Taskboard example packages were removed in b3ba87e,
leaving unresolved imports and obsolete CI jobs.

## Decision

The CLI supervises one generation or build/run process tree at a time. A
POSIX process group or Windows Job Object owns descendants. The CLI joins its
direct child, observes exit status, and reruns generation before serving a
changed contract. Watch inputs exclude build output and generated artifacts.
Clean CLI starters and the PostgreSQL example supply current application proof.
Remove the two orphan Taskboard files and keep historical evidence in the ledger.

## Alternatives

Killing the direct Zig process can lose descendants. Launching an installed
binary directly would change how existing custom run steps receive arguments.
Restoring retired examples would duplicate starter and application evidence.

## Consequences

The CLI owns process handles and watchers. Framework modules and the generator
keep their existing dependencies. Contract projects use their Zig build
`generate` step. The remaining browser smoke belongs to the PostgreSQL example.

## Migration and rollback

The command still forwards normal build flags and run arguments. Projects with
contract inputs can use `--no-generate` to keep a custom generation workflow.
The historical example sources are recoverable from Git before b3ba87e.
