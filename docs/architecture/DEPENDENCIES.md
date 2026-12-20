# Dependency boundaries

## Runtime graph

```text
core/config ───────────────┐
core/services ─────────────┼──> core/builder ──> app ──> http
core/lifecycle ────────────┤         │           │       │
core/module ───────────────┘         └──────────> router │
                                                       ↓
                                                    server
```

The arrows describe imports and ownership direction. `server` depends on the
dispatch contract, but the dispatch contract does not depend on the server.
The module graph calls back into the builder only during configuration; after
`build`, the registry is frozen.

## Optional dependencies

| Dependency | Boundary | Default runtime | Status |
|---|---|---:|---|
| Zig standard library | HTTP values, I/O, JSON | yes | active |
| Koko IDL compiler | build-time contract generation | no | verified example |
| Koko Core | none | no | intentionally not imported |
| Koko WebSocket | optional post-upgrade transport adapter | no | pinned and verified |
| KokoB / storage | database driver integration | no | framework driver contract plus optional PostgreSQL adapter implemented; other vendors deferred |
| PostgreSQL libpq | optional adapter used by `examples/koko-api` and `koko-app` | no | linked through Zig translate-c; isolated migration and generated SDK CRUD passed |
| Node.js / TypeScript | CLI contract generation, repository tooling and browser smoke | no | build and verification tooling |

The core package remains buildable without Node.js, Python, a JVM, Koko Core,
Koko WebSocket or KokoB.

## Ownership rules

- `ApplicationBuilder` owns route and middleware slices after `build`.
- `Runtime` owns the typed registry allocation and module/lifecycle registries.
- A service value is non-owning; the application must keep it alive until
  `Runtime.deinit` and must provide synchronization if a concurrent adapter is
  introduced.
- Request allocations belong to the transport-provided dispatch arena and are
  invalid after response serialization.
