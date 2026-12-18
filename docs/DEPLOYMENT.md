# KokoW deployment notes

KokoW defaults to `127.0.0.1` and bounded request/connection resources. Put a
TLS-capable reverse proxy or platform load balancer in front of the native
listener unless the application supplies and verifies its own TLS transport.
The framework does not claim native HTTPS support from the plain HTTP server.

For process lifecycle, create a `runtime_server.ShutdownController`, pass it
to `Application.runWithShutdown`, and connect the host's SIGTERM/Ctrl-C or
service-stop callback to `request()`. The controller closes the accept socket,
rejects new admissions and drains accepted work. A process supervisor should
still enforce an outer termination deadline because the current drain policy
does not forcibly cancel arbitrary user code.

Production configuration should come from process environment or a bounded
`.env` file during local development. Never commit `.env`, database passwords,
signing keys or certificates. Keep PostgreSQL credentials in the deployment
secret store, run migrations as an explicit release step, and verify backup/
restore separately from application startup.

Before release, run `zig build fmt`, `zig build test --summary all`, the IDL
and codegen drift checks, and a native smoke test on the actual deployment OS.
