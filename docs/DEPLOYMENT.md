# KokoW deployment notes

KokoW defaults to `127.0.0.1` and bounded request/connection resources. Put a
TLS-capable reverse proxy or platform load balancer in front of the native
listener unless the application supplies and verifies its own TLS transport.
The framework does not claim native HTTPS support from the plain HTTP server.

For process lifecycle use `Application.runWithSignals` or install
`runtime.signals.ProcessSignals` on an application-owned ShutdownController
and pass it to `server.serveWithShutdown`. The POSIX SIGTERM/SIGINT and Windows
console Ctrl-C/Break callbacks only set an atomic flag; a normal thread calls
request(). A Windows service host calls request() from its service-stop
callback rather than relying on console events.

Set finite read/write and shutdown budgets. On drain the listener stops
admitting connections and in-flight responses finish without opening another
keep-alive request. At the deadline the runtime cancels cooperative request
tokens and socket I/O and disposes queued connections, then joins workers.
Arbitrary handler code, blocking external libraries and unsupported I/O
backends cannot be forcibly killed safely; configure an outer supervisor
deadline longer than the application's drain budget. The demo, PostgreSQL
example and `koko-app` use the signal-aware entry point.

Production configuration should come from process environment or a bounded
`.env` file during local development. Never commit `.env`, database passwords,
signing keys or certificates. Keep PostgreSQL credentials in the deployment
secret store, run migrations as an explicit release step, and verify backup/
restore separately from application startup.

Before release, run `zig build fmt`, `zig build test --summary all`, the IDL
and codegen drift checks, and a native smoke test on the actual deployment OS.

## Alert thresholds and response

The framework exposes request, status-class, latency, active-connection,
queue, rejection, timeout and health metrics. These are conservative starting
thresholds for the supplied deployment profile, not a universal product SLA:

| Signal | Starting threshold | First response |
|---|---:|---|
| Queue saturation | >= 80% for 5 minutes | inspect slow handlers/dependencies; scale or shed load |
| 5xx error ratio | >= 2% for 5 minutes | inspect structured error code and dependency health; stop promotion |
| Request p95 | > 2x the workload baseline for 5 minutes | compare payload/concurrency and CPU/database latency |
| Dependency failure | readiness failing for 3 consecutive probes | keep liveness up, stop traffic promotion, inspect database/secret |
| Timeout/rejection rate | any sustained increase above the tested baseline | inspect pool, body/connection limits and client retry behavior |

Record the workload, platform, binary SHA, configuration and raw metric window
with every alert. Do not log request bodies, query strings, credentials or SQL.
Resolve an alert by restoring the measured baseline and readiness, then record
the cause and follow-up in the release report.

## Supervised HTTP product

Use the [deployment examples](../examples/koko-api/deploy/) for a supervised
KokoW PostgreSQL API behind Caddy. These files are not installed automatically.
The release unit is manual and uses a separate database credential from the
runtime unit. The runtime unit bounds an uncooperative process with
`TimeoutStopSec=30s` (the app's drain budget is 15 seconds).

### HTTPS and HTTP/3

Set `KOKOW_SITE` to your DNS hostname in Caddy's service environment.
Allow TCP 80/443 for HTTPS and certificate provisioning and UDP 443 for
HTTP/3; also enable UDP/QUIC on any upstream load balancer that terminates
the public connection. Keep KokoW on `127.0.0.1:8090` and do not expose this
port. Caddy negotiates HTTP/1.1, HTTP/2 and HTTP/3; the application upstream
remains HTTP/1.1, including ordinary WebSocket upgrade where configured.
HTTP/3 is not implemented natively in KokoW. The sample exposes only
`/health`: do not publish unauthenticated CRUD or benchmark endpoints.
Only trust forwarded addresses behind an explicitly configured trusted proxy.

Check a real endpoint with an HTTP/3-capable client, once authorized:

```sh
curl --http3-only --fail --write-out '\nHTTP/%{http_version}\n' https://YOUR_DOMAIN/health
```

Expect HTTP version `3`; an `Alt-Svc` response is not proof that UDP is
reachable. Run the isolated gate with `zig build -Doptimize=ReleaseSafe`
and `node scripts/edge-smoke.ts` (Caddy and an HTTP/3-capable curl required).
It uses a throwaway CA, verifies the certificate, rejects the untrusted
connection, exercises h1/h2/h3 and reloads the proxy to switch to a second
local backend and back. Neither system trust nor a live service is changed.

## File-mounted secrets and release migrations

Set `KOKOW_ENV=production` in the process environment, not in a local .env.
The PostgreSQL application then ignores dotenv and refuses a connection
string in command-line arguments. Use either DATABASE_URL or DATABASE_URL_FILE
(or DB_* and DB_PASSWORD/DB_PASSWORD_FILE), never both forms of the same
secret. File paths are trusted deployment configuration. The loader bounds
the size, reads a regular file, strips one trailing CRLF/LF from a file
secret, rejects empty/NUL/ambiguous values and wipes its owned copies on
release. It cannot erase copies held by the process environment, OS or
libpq. Keep secret files readable only by the service account; do not log them.

Run the migration step in the release job before starting new replicas:
`KOKOW_ENV=production KOKOW_MIGRATE_ONLY=1 koko-api` (with the same injected config). It exits
without opening the listener. In production the default is no automatic migration, and the sample service
also explicitly sets `KOKOW_AUTO_MIGRATE=0`. Development still migrates on
startup by default. Readiness rejects a database without the required table
shape; it is not a complete compatibility audit of the schema. Rotate credentials
through the deployment secret store, start new instances, verify readiness,
then drain old instances; a process-local opaque session does not survive
restart. Use an external persistent identity/session provider when products
need that property.

## Database recovery and rollback

The disposable recovery drill is `node examples/koko-api/restore-smoke.ts`
after building the PostgreSQL example and setting KOKOW_TEST_DATABASE_URL to
an isolated local kokow_test database. It takes a custom-format pg_dump,
creates a uniquely named fresh DB, restores into that DB, and verifies the
actual generated SDK reads the source fixture and can create/delete a new
row. Before restore the new database must return 503 without creating its
schema. The temporary dump and test data are cleaned up; it never restores
over the source. The drill also runs the explicit migration step and secret-file
production mode. CI exercises this on PostgreSQL 17.

Before exposing a real product: configure encrypted off-site backups,
define recovery-point/time objectives, restore a representative backup in a
private staging environment, validate row counts and application flows, and
record the previous compatible binary and schema migration/rollback plan.
Rehearse traffic switching and rollback with a test deployment, including
an active request at supervisor shutdown. Never restore over a running
production database as a test. The CI drill is not a production restore or
a substitute for verifying actual HTTPS and secret rotation.


### Staging promotion and rollback

1. Retain the previous release artifact and database backup. Stage an
   immutable new release under the candidate path; do not overwrite the
   currently running artifact.
2. Confirm old and new application builds both support the post-migration
   schema. Apply only compatible migrations before a rolling switch.
   Run the sample migration unit with the DDL credential; start the
   candidate with the lower-privilege application credential.
3. Check the candidate directly and through the edge (HTTPS and HTTP/3,
   health and authenticate/read/write for the real product). Promote only
   after the expected revision and readiness are both verified.
4. If verification fails, keep or switch traffic back to the previous
   compatible binary and drain the candidate. A traffic rollback does not
   revert the database schema. For an incompatible change, use a separate
   recovery plan and a fresh database, never an in-place test restore.
5. Record the deployed binary checksum, database migration, health evidence,
   backup location and recovery time. Verify actual supervision and
   credentials in private staging before enabling public routes.

### Database roles and probes

Use a schema/migration owner and distinct login roles for the API and
maintenance. Grant CONNECT on the application database separately.
Run [grant-runtime.sql](../examples/koko-api/deploy/grant-runtime.sql)
as the schema owner after migrations with `runtime_role` and
`maintenance_role` set to provisioned role names. The API role must not be
a member of the owner role or inherit CREATE on the application schema.
On clusters that grant CREATE on `public` through PUBLIC, provision a
restricted schema/database or revoke that grant as part of the reviewed
database setup; granting narrower privileges alone does not remove it.
Schedule the bounded receipt purge with the maintenance role.

Mount `kokow.mountHealthProbes` when the application wants framework-owned
`/live` and `/ready` endpoints. Probe `/live` over loopback to decide whether
the serving process is responsive. Use `/ready` or the application's database
health route for traffic readiness: a reachable process on an incompatible or
unavailable database is still not ready. Do not restart every replica solely
because the database probe is temporarily 503.

### Repeat the isolated release drill

`examples/koko-api/staging-smoke.ts` refuses non-loopback connections and
requires `KOKOW_STAGING_ALLOW_CREATE=1`. Point
`KOKOW_TEST_DATABASE_URL` at a disposable `kokow_test` PostgreSQL database
on **127.0.0.1**, using a test role that can create temporary databases and
roles. Do not run this on a shared or production cluster. Set
`KOKOW_PREVIOUS_API_BIN` and `KOKOW_CANDIDATE_API_BIN` to distinct ReleaseSafe
binaries. The CI baseline is the last compatible authorization build
`a68664e` (with the optimized registry fix); advance it intentionally when changing deployment contracts.
Caddy and an HTTP/3-capable curl are required.

```sh
node examples/koko-api/staging-smoke.ts
```

The report includes both binary SHA-256 digests and the checks that passed.
The drill applies migrations through a mounted schema-owner secret, boots
the API with narrower grants, switches authenticated traffic through
verified local TLS/HTTP/3, rotates the bearer with overlap, rolls back without
re-enabling the old token, verifies graceful process exit, and restores a
backup into a fresh database. Secrets, roles and databases are removed
afterward. This does not test your public certificate, firewall,
actual systemd service, or live backup retention.
