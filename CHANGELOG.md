# Changelog

## Unreleased (0.1.0)

Before 1.0, a minor version may change the public API. Such changes are listed
here under **Changed**.

### Added

- `install.ps1` and `install.sh`, which build and install the `kokow` command.
- `kokow new` creates a module-based application, and
  `kokow generate resource` adds a module and registers it.
- Typed input: `ctx.body(T)`, `ctx.paramAs` and `ctx.queryAs`, with rules
  declared on the request type (`pub const rules`) and checked at compile time
  for unknown names.
- OpenAPI 3.1 generated from routes and types: `app.describe` and
  `app.serveOpenApi`.
- `app.onError` to replace the error response.
- `jwt` (HS256), `Cookie` and `Response.withCookie`, Server-Sent Events
  (`sse`), gzip middleware (`compression`), `ctx.clientIp` and
  `rate_limit.peerKey`.
- PostgreSQL as an opt-in module: `-Dwith-postgres=true` builds
  `kokow_postgres`, and `kokow generate database` adds it to a project.
- `Database.rollback`, `kokow migrate [down <version>]`, and the optional driver
  callbacks `run_script` and `remove_migration`.
- `zig build bench` measures loopback throughput and latency.

### Fixed

- A `HEAD` request carrying `Content-Length` or chunked framing, or an
  oversized chunk size, no longer crashes the process. Request bodies are now
  decoded by KokoW instead of `std`.
- Chunk sizes, `Content-Length` and `Transfer-Encoding` are parsed strictly,
  and framing headers are refused on methods without a body.
- Memory for a request body grows with the bytes received, not with the size
  the client announced.
- Shutdown no longer waits for the read timeout of idle connections.
- `204` and `304` responses keep the connection instead of announcing
  `connection: close`.
- `Connection: close` is honored inside a token list.
- Temporary accept errors (descriptor limits, early resets) no longer stop the
  server.
- URL-encoded form values accept line breaks and tabs.
- `SafeUrl` rejects protocol-relative `//host` links.
- A CORS response to a denied origin carries `Vary: Origin`.
- `shutdown_timeout_ms` now defaults to 10 seconds instead of unlimited.
- Windows: expired or canceled socket reads now end. Half-open silent peers
  could previously hold every connection thread (ADR-0067).
- PostgreSQL migrations may hold several statements, take a lock so instances
  starting together do not collide, and are not cut off by
  `statement_timeout`.
- A streaming response reaches the client when the writer is flushed.
- Outside Linux, shutdown wakes the listener with a local connection, so it no
  longer depends on how the platform treats `shutdown` on a listening socket.
- A request must arrive within one absolute deadline (ADR-0065).
- A file opened for a single response can be closed after it is sent.
- A second server can no longer bind a port already in use (ADR-0068).

### Removed

- The product-image tool and `koko-app/`, which are not part of the framework,
  and the TypeScript package generated from removed code generators.
- The IDL code generators, `zig build compile-fail` and the CLI templates that
  needed them. Entries below that mention them describe history.

### Changed

- `max_workers` defaults to 64 instead of 4. Handlers that relied on at most
  four running at once must set it.
- A handler error is answered with a JSON body. `BadRequest`,
  `ValidationFailed`, `Unauthorized`, `Forbidden`, `NotFound`, `Conflict`,
  `PayloadTooLarge`, `UnprocessableEntity`, `TooManyRequests`,
  `ServiceUnavailable` and `PoolExhausted` give their status; any other error
  is logged and answered with 500.
- `Route` has a new `doc` field and `Request` a new `peer` field.
- The `body` parameter of `Context.text`, `html`, `file` and `stream` is now
  named `content`.
- Added `server.Options.port_attempts` and `on_listening` for optional port
  fallback and announcing the bound address (ADR-0076).
- `web.assets.handler` computes each ETag once instead of on every request, and
  no longer needs a raised branch quota for larger manifests (ADR-0075).
- Added `web.assets.Store` for gzip, ETags and versioned immutable URLs on files
  prepared at startup, and `web.assets.version` (ADR-0075).

- On Linux and Windows, connections waiting for a request no longer hold a
  connection thread; up to 4096 can wait (ADR-0074).

- Read and write timeouts default to 10 seconds instead of unlimited
  (ADR-0065).
- Up to 128 connections are served at once, separately from the handler
  slots (ADR-0066).
- `kokow new` fetches the latest framework instead of a fixed revision
  (ADR-0069).
- CLI mistakes print an explanation instead of an error trace.
- Newer Koko-IDL revision, run with `--utf8-strings` (ADR-0070). Contracts and
  handlers are unchanged. It accepts nested generics and the empty enum value.
- Errors returned by handlers are logged.
- `kokow doctor` also checks tool versions and the default port.

### Added

- MIT license.
- `zig build compile-fail` for the template safety fixtures.
