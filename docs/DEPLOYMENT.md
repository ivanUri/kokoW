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
