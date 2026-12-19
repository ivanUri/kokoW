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
deadline longer than the application's drain budget. The demo, Taskboard
and PostgreSQL example now use this signal-aware entry point.

Production configuration should come from process environment or a bounded
`.env` file during local development. Never commit `.env`, database passwords,
signing keys or certificates. Keep PostgreSQL credentials in the deployment
secret store, run migrations as an explicit release step, and verify backup/
restore separately from application startup.

Before release, run `zig build fmt`, `zig build test --summary all`, the IDL
and codegen drift checks, and a native smoke test on the actual deployment OS.

## Supervised HTTP product

Example Caddy edge configuration (replace the hostname with your verified
domain and configure DNS before deployment):

```caddyfile
app.example.com {
    reverse_proxy 127.0.0.1:8090
}
```

Keep the KokoW listener on loopback and firewall the internal port. The edge
owns TLS certificates and renewal, and can proxy WebSocket upgrade. Do not
trust forwarded client addresses unless configured for a trusted proxy.
A deployment on Linux can run the app as a dedicated unprivileged account
under systemd with `Restart=on-failure`, `KillSignal=SIGTERM` and
`TimeoutStopSec=30s` for the example's 15-second drain budget. Keep the
supervisor's outer timeout longer than the configured drain interval and
dependency timeouts. These are example settings, not a verified live deployment.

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
`KOKOW_MIGRATE_ONLY=1 koko-api` (with the same injected config). It exits
without opening the listener. Set `KOKOW_AUTO_MIGRATE=0` for the normal
service. Development still migrates on startup by default. Rotate credentials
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
row. The temporary dump and test data are cleaned up; it never restores over
the source. The drill also runs the explicit migration step and secret-file
production mode. CI exercises this on PostgreSQL 17.

Before exposing a real product: configure encrypted off-site backups,
define recovery-point/time objectives, restore a representative backup in a
private staging environment, validate row counts and application flows, and
record the previous compatible binary and schema migration/rollback plan.
Rehearse traffic switching and rollback with a test deployment, including
an active request at supervisor shutdown. Never restore over a running
production database as a test. The CI drill is not a production restore or
a substitute for verifying actual HTTPS and secret rotation.
