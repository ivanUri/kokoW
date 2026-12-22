# Contributing to KokoW

## Setup

Zig 0.17.1 and, for code generation and repository scripts, Node.js 22.18 or
newer. No package installation is needed for the native framework.

```sh
zig build
zig build test
```

## Before opening a pull request

```sh
node scripts/architecture.ts
zig build fmt
zig build test
zig build compile-fail
node scripts/smoke.ts
```

If you changed the CLI or a project template, also run `node
scripts/cli-smoke.ts`. If you changed contracts or WebSocket code, run
`zig build -Dwith-idl=true idl-check` or
`zig build -Dwith-websocket=true websocket-check`.

## Rules

- [AGENTS.md](AGENTS.md) defines module ownership and allowed dependencies.
- A change to a boundary, dependency, public API or ownership model needs an
  ADR in [docs/architecture/adr](docs/architecture/adr) and updates to
  `STRUCTURE.md`, `MODULE_MATRIX.json` and `MIGRATION_REPORT.md`.
- Put tests next to the boundary they verify.
- Report only what you ran: record command, toolchain, platform and result in
  [docs/PROGRESS.md](docs/PROGRESS.md).
