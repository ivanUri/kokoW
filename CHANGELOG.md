# Changelog

## Unreleased (0.1.0)

Before 1.0, a minor version may change the public API. Such changes are listed
here under **Changed**.

### Added

- `install.ps1` and `install.sh`, which build and install the `kokow` command.
- `kokow new` creates a module-based application, and
  `kokow generate resource` adds a module and registers it.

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
- A request must arrive within one absolute deadline (ADR-0065).
- A file opened for a single response can be closed after it is sent.
- A second server can no longer bind a port already in use (ADR-0068).

### Removed

- The product-image tool and `koko-app/`, which are not part of the framework,
  and the TypeScript package generated from removed code generators.
- The IDL code generators, `zig build compile-fail` and the CLI templates that
  needed them. Entries below that mention them describe history.

### Changed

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
- Up to 128 connections are served at once, separately from the 4 handler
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
