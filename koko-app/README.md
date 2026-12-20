# KokoW production-layout application

Use Zig 0.17.1, Node.js 24 and the PostgreSQL libpq development files. On
Windows put the PostgreSQL `bin` directory on PATH and pass `-Dpg-root`
if the installation differs from the default PostgreSQL 15 path.

```sh
zig build run
zig build test
zig build generate
```

Use a dedicated PostgreSQL database. Set `DATABASE_URL` in the environment or
in an ignored `.env`. With a database configured the app runs ordered
migrations before serving in development. Set `KOKOW_SEED=1` in development to
apply the idempotent metadata seed. Production defaults to
`KOKOW_AUTO_MIGRATE=0`, requires `DATABASE_URL` and a bearer credential, and
runs migrations as an explicit release action:

```sh
KOKOW_ENV=production KOKOW_MIGRATE_ONLY=1 zig build run
KOKOW_ENV=production KOKOW_AUTO_MIGRATE=0 zig build run
```

The first command applies migrations and exits without opening a listener. The
second starts the serving process. Use `zig build run -- 9000` to change the
port. Without a database, development `/health` returns `not_configured` and
`/ready` returns 503.

Provision a random 64-hex operator token via `KOKOW_APP_BEARER_FILE` or
`KOKOW_APP_BEARER` and use it as the bearer for `/v1/items`. An empty
configuration denies item access. The in-process credential expires 24 hours
after provisioning. The operator can work with all items in this app database.
Integrate a product identity and resource authorization policy before using
the app for multiple tenants. `/openapi.json` serves the build-generated
contract. `generated/health.ts` preserves the reference client and
`generated/api.ts` includes KokoWatch routes.

Collection reads accept `limit` (1–100, default 25), `offset` (0–10000),
`filter` (literal, case-sensitive name substring) and `sort`
(`id_asc`, `id_desc`, `name_asc`, `name_desc`). Ties in name sorting are
resolved by ID. `GET /items` is a compatibility alias for the protected
collection read. Breaking API changes use a new versioned prefix. Before
retiring an existing version, publish its replacement and retirement date in
the API change log and advertise the sunset on the affected responses.

Successful item changes record the action, actor, item ID and time in the same
database statement. To remove up to 1000 records older than a chosen retention
window, run `zig build run -- audit-prune 30` with the designated database
maintenance credential. Agree on the production retention and deletion policy
before scheduling this command.

## KokoWatch foundation

KokoWatch data is stored in KokoB, not PostgreSQL. Set `KOKOW_STORAGE_PATH`
(default `data/kokowatch`) to a persistent writable directory. The first
contract slice registers/lists normalized Shopee shops and products, then
records integer minor-unit prices with a KokoB-backed product history:

```sh
zig build generate
zig build run
curl -H "Authorization: Bearer $KOKOW_APP_BEARER" \
  -H "content-type: application/json" \
  -d '{"url":"https://shopee.vn/example-shop"}' \
  http://127.0.0.1:8080/api/v1/shops
curl -H "Authorization: Bearer $KOKOW_APP_BEARER" \
  http://127.0.0.1:8080/api/v1/shops
```

The product and price operations are `POST /api/v1/products`,
`GET /api/v1/products`, `POST /api/v1/prices` and
`GET /api/v1/products/:product_id/prices`. Use the generated
`generated/api.ts` client for typed calls.

For a local load test, see `docs/MOCK_LOAD.md`. It generates 100 shops and 90
days of explicit mock observations without mixing fixtures into production
startup.

The source adapter currently normalizes public Shopee URLs only. Live
collection returns an explicit permission error; it does not bypass CAPTCHA or
access controls and does not generate fake data. See `docs/` for the storage,
collection, API, security and deployment boundaries.

## Verification and containers

Build the app and run `node koko-app/sdk-smoke.ts` from the repository root
with `KOKOW_APP_TEST_DATABASE_URL` pointing to an isolated loopback database
named `koko_app_test` and `psql` on PATH. The smoke uses the generated SDK and covers authorization,
CRUD, validation, HEAD, 204, regeneration-compatible OpenAPI, restart and
audit retention.

For Docker, build the ReleaseSafe executable on Ubuntu 24.04 for the target
container architecture, then run `docker build -t kokow-app .` from
`koko-app`. The Compose setup is for local development. Provide
`POSTGRES_PASSWORD`, `KOKOW_COMPOSE_DATABASE_URL` for host `postgres` and
`KOKOW_APP_BEARER` before `docker compose up --build`.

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

The Dockerfile uses production-safe defaults (`KOKOW_ENV=production` and
`KOKOW_AUTO_MIGRATE=0`) and includes a container healthcheck. Compose overrides
these values for local development and waits for PostgreSQL health before
starting the API.
