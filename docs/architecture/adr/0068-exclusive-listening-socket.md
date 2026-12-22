# ADR-0068: Own the listening socket so a port cannot be shared

## Status

Accepted

## Context

A second server could bind a port already in use and neither reported it. Zig
0.17.1 binds every Windows listener in a shareable mode, with or without
`reuse_address`, and on POSIX `reuse_address` also sets `SO_REUSEPORT`.
`kokow doctor` therefore reported a busy port as free.

## Decision

`runtime/listener.zig` creates the listening socket: Winsock with
`SO_EXCLUSIVEADDRUSE` on Windows, `SO_REUSEADDR` without `SO_REUSEPORT`
elsewhere. It returns a `std.Io.net.Server`, so accepting is unchanged. The
caller releases it with `listener.close`. The CLI imports the same file, so
`doctor` judges a port as the server does.

## Alternatives

- Remove `reuse_address`: has no effect on Windows, and on POSIX prevents a
  restart while connections are in `TIME_WAIT`.
- Connect to the port before binding: racy, and misses reserved ranges.

## Consequences

- A busy port fails with `error.AddressInUse` or `error.AccessDenied`.
- Running several server processes on one port for load sharing no longer
  works. It was never a documented feature.
- On Windows the runtime links `ws2_32`.
- The CLI build now compiles one runtime source file.

## Migration / rollback

No public API changes. Reverting restores silent port sharing.
