# KokoW production application skeleton

Use Zig 0.17.1. Node.js 24 is required for contract code generation during
build and test.

```sh
zig build run
zig build test
zig build generate
```

Open <http://127.0.0.1:8080/health>, <http://127.0.0.1:8080/ready> or
<http://127.0.0.1:8080/openapi.json>. Use `zig build run -- 9000` for a
different port.

## Application layout

- `src/main.zig`: process startup and signal-aware graceful shutdown.
- `src/app.zig`: composition root; owns application services and wires KokoW.
- `src/config/`: typed application settings loaded from `.env`/process env.
- `src/modules/`: feature boundaries with module/controller/service/repository/DTO layers.
- `src/infrastructure/`: database, auth and logging adapters.
- `src/middleware/`: request pipeline components.
- `src/shared/`: transport-independent error and response helpers.
- `src/tests/`: route and integration tests.
- `contracts/`: IDL signatures and HTTP mappings.
- `generated/`: generated Zig contract, OpenAPI document and TypeScript SDK.
- `migrations/`: SQL migration sources and the migration registry.
- `seed/`: explicit development seed SQL and the native seed registry.
- `Dockerfile` and `docker-compose.yml`: local container topology.
- `.env.example`: application and PostgreSQL configuration.

The folders are wired now so the application has one composition root, one DI
registry and explicit ownership boundaries. PostgreSQL connection creation,
CRUD SQL, auth policy and migration execution are implementation phases on top
of this structure; unsupported operations return explicit errors instead of
pretending to be complete.
