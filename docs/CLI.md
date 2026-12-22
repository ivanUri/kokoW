# KokoW CLI reference

The CLI is a native Zig executable installed by the root build:

```sh
zig build -Doptimize=ReleaseFast
```

Commands:

```text
kokow new <name> [--template minimal|api|fullstack] [--framework-path PATH]
kokow dev [--no-generate] [zig build options] [-- app arguments]
kokow build [zig build options]
kokow run [zig build options] [-- app arguments]
kokow test [zig build options]
kokow check
kokow doctor
kokow generate route|module|middleware|service <name>
kokow generate [zig build options]
```

`new` refuses an existing destination and embeds versioned project templates.
By default it fetches the latest KokoW revision and records the
commit and hash in the project's `build.zig.zon`, so the project keeps building
the same way until you fetch again. This needs network access. Pass
`--framework-path PATH` to develop against a local checkout. The Koko-IDL
compiler revision is fixed by the template.
Each starter separates process startup, application composition, local config,
route handlers and tests. API and fullstack compile and test an IDL-backed
health route; minimal uses a handwritten route. Node.js 22.18 or newer is used for code
generation, not for serving the native app. See the [Quickstart](QUICKSTART.md)
for shell-specific instructions and the folder map.
`dev` watches the project build files, `src/`, `contracts/` and root-level
IDL and HTTP mappings. It runs `zig build generate` when the project has
contract inputs and on subsequent contract edits, then runs `zig build run`.
Generated output and build caches are outside the watch set. A failed build,
generation or child exit is reported and the watcher waits for another edit.
Ctrl-C stops the active tree. On Windows, local path dependencies require
the checkout and the new project on the same volume. Use `--no-generate` for
projects with a custom generation step.

`build` and `test` forward extra options to Zig. `generate` exports the
IDL-derived contract, native adapter, OpenAPI and TypeScript SDK in
`generated/`. The fullstack frontend uses the generated SDK.

`run` forwards to `zig build run`. `check` runs the project test step and, in
the KokoW repository, the existing architecture governance script. `doctor`
checks the two Zig build manifests and the Zig executable. Source generators
create one non-overwriting file under `src/routes`, `src/modules`,
`src/middleware` or `src/services`; they do not edit the application
composition root, so registration remains explicit and reviewable.

The CLI has no Python dependency and is not linked into native application
runtime code.
