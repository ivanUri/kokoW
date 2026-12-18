# koko-api

This is a real PostgreSQL-backed KokoW API intended for `curl` and throughput
smoke tests. It uses the installed PostgreSQL `libpq` client, KokoW's bounded
database pool, Runtime lifecycle and migration engine.

## Structure

```text
src/
├── main.zig                 # process entrypoint and lifecycle orchestration
├── config.zig               # CLI/environment configuration
├── app.zig                  # framework/application composition
├── database/
│   └── migrations.zig       # ordered schema migrations
├── http/
│   └── errors.zig           # transport-level error responses
└── modules/
    └── items/
        ├── model.zig        # API/domain representation
        ├── repository.zig   # PostgreSQL queries
        ├── handlers.zig     # request/response mapping
        └── module.zig       # routes and module registration
```

## Run on Windows

Ensure PostgreSQL 15 is installed and `libpq.dll` is available on `PATH`:

```powershell
cd examples/koko-api
Copy-Item .env.example .env
# Edit .env and set the database values.
zig build
zig build run -- 8090
```

`koko-api` loads `.env` from the current working directory. Existing process
environment variables take precedence, and `.env` is ignored by Git. The
separate `DB_*` variables are assembled into a safe libpq connection string.
`DATABASE_URL` and a connection string as the second CLI argument remain
supported as deployment overrides.

If PostgreSQL is installed elsewhere:

```powershell
zig build -Dpg-root="C:/Program Files/PostgreSQL/16"
zig build run -- 8090
```

The process runs migrations on startup. It creates `kokow_schema_migrations`
and `kokow_items` in the selected database.

## Performance API

The `/bench/*` routes are deterministic workloads for measuring KokoW's native
HTTP path rather than business CRUD:

- `GET /bench/plain` — static zero-copy plaintext response.
- `GET /bench/json` — small JSON serialization and response allocation.
- `GET /bench/cpu/1000` — bounded native CPU/hash work.
- `GET /bench/bulk/100` — bounded allocation and bulk JSON serialization.
- `GET /bench/database` — PostgreSQL connection-pool round-trip.

From the repository root, run the reproducible harness after a ReleaseFast
build:

```sh
zig build -Doptimize=ReleaseFast
node benchmarks/koko-api.ts --iterations 1000 --concurrency 32 --warmup 200
```

## Curl API

```sh
curl http://127.0.0.1:8090/health
curl http://127.0.0.1:8090/api/items
curl -X POST http://127.0.0.1:8090/api/items \
  -H 'content-type: application/json' \
  -d '{"name":"first item"}'
curl http://127.0.0.1:8090/api/items/1
curl -X DELETE http://127.0.0.1:8090/api/items/1
```

## Current limits

- The example is localhost-only and has no authentication, TLS or pagination.
- The PostgreSQL adapter uses synchronous libpq calls behind the bounded pool;
  pool width limits concurrent database work.
- Secrets come from `DB_PASSWORD` or `DATABASE_URL`; production secret
  rotation and retry policy are not implemented yet.
- The next core batch should add prepared-statement caching, health/reconnect
  policy, request cancellation propagation to libpq, structured repository
  helpers and benchmark/CI coverage against a real PostgreSQL service.
