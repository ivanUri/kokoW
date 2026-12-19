# koko-api

This is a real PostgreSQL-backed KokoW API with IDL-generated HTTP routing, OpenAPI and TypeScript SDK plus throughput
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

## Contract-first workflow

`contracts/items.idl` owns the native value/operation types;
`contracts/items.http.json` projects them onto HTTP. Build-time Zig and Node
generate the binding and SDK, with no Node dependency at runtime.
`zig build generate` updates `generated/items.openapi.json` and
`generated/items.ts`. The generated route adapter calls contextual handlers
using the request allocator and database service. Existing item list JSON
remains an array; PATCH adds a typed update endpoint.

## Run on Linux

Install the PostgreSQL client development package (e.g. Debian/Ubuntu
`libpq-dev`), and provision a database you control. Set `DATABASE_URL`
or the documented DB variables. Build from this directory with `zig build`.
For custom installations pass `-Dpg-include=/path/include` and
`-Dpg-lib=/path/lib`. For macOS/Homebrew, use `-Dpg-root` pointing to
the libpq prefix.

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
(cd examples/koko-api && zig build -Doptimize=ReleaseFast)
node benchmarks/koko-api.ts --iterations 1000 --concurrency 32 --warmup 200
```

## Curl API

For a private development instance, `$AUTH_HEADERS` is a path to a private
file containing one `Authorization: Bearer …` header. Use the id returned by
POST; keep the same idempotency key when retrying that same creation.

```sh
curl http://127.0.0.1:8090/health
curl -H @"$AUTH_HEADERS" http://127.0.0.1:8090/api/items
curl -H @"$AUTH_HEADERS" -H 'content-type: application/json' \
  -H 'Idempotency-Key: local-demo-create-001' \
  -d '{"name":"first item"}' http://127.0.0.1:8090/api/items
```

## Real SDK integration test

Use only an isolated test database. From the repository root:

```sh
(cd examples/koko-api && zig build && zig build generate)
KOKOW_TEST_DATABASE_URL=postgresql://test:test@127.0.0.1:5432/kokow_test node examples/koko-api/sdk-smoke.ts
```

This starts the native server, performs CRUD with the generated SDK, verifies
structured errors, tests parallel requests and restarts against the same
database. Test records are cleaned up. Do not use a production database.
Set `KOKOW_TEST_RECOVERY=1` with `psql` installed to terminate only the
uniquely tagged test sessions and verify reconnection.
For the database benchmark, set DATABASE_URL to the isolated test database
and add `--database` to the benchmark command.

## Current limits

- The example is localhost-only and has no authentication, TLS or pagination.
- The PostgreSQL adapter uses synchronous libpq calls behind the bounded pool;
  pool width limits concurrent database work.
- Secrets come from `DB_PASSWORD` or `DATABASE_URL`; production secret
  rotation and retry policy are not implemented yet.
- The pool retires detected unhealthy idle handles, without replaying SQL.
  This example uses 5-second connect/statement and 2-second lock timeouts.
  Prepared-statement caching and in-flight synchronous libpq cancellation
  remain out of scope.
- JSON item IDs are restricted to JavaScript safe integers.

### Production configuration and recovery drill

Inject KOKOW_ENV=production and DATABASE_URL_FILE (or DATABASE_URL, but not
both). Run KOKOW_MIGRATE_ONLY=1 once in the release step and run the service
with KOKOW_AUTO_MIGRATE=0 behind a TLS reverse proxy. SIGTERM drains the
native runtime with a 15-second cooperative budget. See
[deployment](../../docs/DEPLOYMENT.md).

`node restore-smoke.ts` exercises pg_dump, a fresh disposable PostgreSQL
database restore, and generated SDK reads/writes. It requires
KOKOW_TEST_DATABASE_URL pointing to a loopback kokow_test database and
PostgreSQL client tools; it refuses non-test databases and never restores
over the source.

The production process does not register benchmark routes and defaults to
explicit release migrations. Its database health check requires the items
table shape. See [deployment](../../docs/DEPLOYMENT.md) for sample Caddy
HTTPS/HTTP/3 and systemd units. The sample edge exposes only /health;
authenticate and authorize the actual product's routes before public use.

## Optional Swagger UI

After setting the application database connection as above, from
`examples/koko-api` run:

```sh
npm ci --ignore-scripts
KOKOW_API_DOCS=1 zig build run -Dwith-api-docs=true
```

In PowerShell set `$env:KOKOW_API_DOCS = "1"` before the build/run command.
Open <http://127.0.0.1:8090/docs>. `/openapi.json` is generated during the
build from the same mapping as the SDK; the browser never fetches a CDN.
Read operations can be executed from the page; write operations are
documented but not executable there. The browser restriction is not
authorization to call the underlying API.

The default binary contains no Swagger UI assets. Even with the optional
build, the routes are off unless requested, and always absent in the
example's production mode. The development/staging listener must be on
loopback; configure access control separately if giving a private staging
team remote access. Never publish the build's documentation or data endpoints
through the production proxy without an explicit access policy.

`node api-docs-smoke.ts` runs the optional browser test against
`KOKOW_TEST_DATABASE_URL` (a disposable loopback test database). Install
Chromium with Playwright first, or point `CHROMIUM_PATH` at an existing
Chromium binary.

## Authenticated CRUD

`/health` is public; every item route requires a bearer, even on loopback.
Set `KOKOW_API_IDENTITIES_FILE` to an owner-readable secret file with lines
`principal 64-lowercase-hex-random-token expiry-as-Unix-seconds`.
Use random 32-byte credentials, keep them out of Git and logs, and expire
them within 30 days. Development fixtures can use `KOKOW_API_IDENTITIES`
instead; production accepts only the file. Multiple expiring credentials
can share a principal during rotation. Restart/redeploy to load a new file.
Without a provisioned credential all CRUD access is denied. Example:

```ts
const client = new ItemsServiceClient({ baseUrl, bearerToken });
```

A valid identity only sees its own data. Other owners' IDs return the same
404 as nonexistent IDs. Rows from before the ownership migration are
preserved and hidden until a trusted operator explicitly assigns ownership.
Do not expose a pre-authorization rollback revision on the public edge.
This is operator-provisioned API access, not a public signup or login system.


## Write retries and quotas

POST requires exactly one `Idempotency-Key` of 1–128 letters, digits, or
`._~-`. The SDK creates a random key per call by default. To retry the
same user action after a timeout, generate a key before the first call,
persist it with that action, and pass it as the second argument on every
retry. The same authenticated owner, key and name replay the original
201 response for 24 hours, even after an update or deletion. A different
name with the same key returns 409. After the 24-hour window, creating
with the same key can create another item; do not retry blindly.

POST, PATCH and DELETE attempts count against an authenticated owner's
per-process budget (`KOKOW_WRITE_RATE_LIMIT`, default 120 per minute).
Excess writes return 429 with `Retry-After`; reads and health do not consume
this write budget. A retry also counts against the budget. The quota is
not a distributed limit and does not protect unauthenticated edge traffic.
Before deployment, schedule the [bounded receipt purge](deploy/purge-expired-create-keys.sql)
and monitor its backlog. The receipt preserves the response after item
deletion until purge, so include it in your data retention policy.
