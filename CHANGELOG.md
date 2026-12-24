# Changelog

## Unreleased (0.1.0)

Before 1.0, a minor version may change the public API. Such changes are listed
here under **Changed**.

### Fixed

- Windows: expired or canceled socket reads now end. Half-open silent peers
  could previously hold every connection thread (ADR-0067).
- A request must arrive within one absolute deadline (ADR-0065).
- A file opened for a single response can be closed after it is sent.
- A second server can no longer bind a port already in use (ADR-0068).

### Changed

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
