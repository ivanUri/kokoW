# KokoW CLI reference

The CLI is a native Zig executable installed by the root build:

```sh
zig build -Doptimize=ReleaseFast
```

Commands:

```text
kokow new <name> [--template minimal|api|fullstack] [--framework-path PATH]
kokow dev
kokow build [zig build options]
kokow test [zig build options]
kokow generate [zig build options]
```

`new` refuses an existing destination and embeds versioned project templates.
The default dependency is the pinned KokoW repository revision. Pass
`--framework-path PATH` to develop against a local checkout. Both modes resolve
the generators through Zig's dependency path and pin the host Koko-IDL compiler.
Each starter separates process startup, application composition, local config,
route handlers and tests. API and fullstack compile and test an IDL-backed
health route; minimal uses a handwritten route. Node.js 24 is used for code
generation, not for serving the native app. See the [Quickstart](QUICKSTART.md)
for shell-specific instructions and the folder map.
`dev` starts `zig build run`, watches Zig/IDL/JSON inputs and restarts the
child after a change. Child processes inherit standard handles and are killed
before restart. `build` and `test` forward extra options to Zig. `generate`
exports the IDL-derived contract, native adapter, OpenAPI and TypeScript SDK
in `generated/`. The fullstack frontend uses the generated SDK.

The CLI has no Python dependency and is not linked into native application
runtime code.
