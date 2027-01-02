# Contributing to KokoW

## Setup

Zig 0.17.1. No package installation is needed.

## Before opening a pull request

```sh
zig build fmt
zig build test
zig build test -Doptimize=ReleaseSafe
zig build examples
```

If you changed WebSocket code, also run
`zig build -Dwith-websocket=true websocket-check`.

## Rules

- [AGENTS.md](AGENTS.md) defines module ownership and dependency rules.
- Put tests next to the boundary they verify.
- Describe changes to a public API or ownership model in
  [CHANGELOG.md](CHANGELOG.md).
- Report only what you ran, with toolchain and platform.
