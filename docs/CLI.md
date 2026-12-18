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
The default dependency path is `..`, which is suitable for creating an app
next to a checked-out KokoW repository; use `--framework-path` elsewhere.
`dev` starts `zig build run`, watches Zig/IDL/JSON inputs and restarts the
child after a change. Child processes inherit standard handles and are killed
before restart. `build` and `test` forward extra options to Zig. `generate`
invokes the project's `generate` build step so projects remain free to choose
their pinned IDL compiler and output layout.

The CLI has no Python dependency and is not linked into native application
runtime code.
