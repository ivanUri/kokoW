# ADR-0066: Separate connection threads from handler slots; release response files

## Status

Accepted. Addresses the idle-connection limitation recorded in ADR-0065.

## Context

`max_workers` (default 4) bounded both handlers and connections being read, so
four silent peers stopped the server until their read deadline. Separately, a
`FileBody` had no release hook: a handler cannot close the file before
serialization and nothing ran afterwards, so opening a file per request leaked
the handle.

## Decision

- The pool starts `max(max_workers, connection_threads)` threads;
  `connection_threads` defaults to 128. A `std.Io.Semaphore` with `max_workers`
  permits is held around handler dispatch only, not while reading or writing.
- On Windows each connection thread commits 256 KiB and grows into the
  executable's stack reserve, because Zig commits the requested size up front.
- `FileBody.release` is an optional hook run once by `Response.deinit`;
  `FileBody.close` closes a per-request file. Serialization releases stream and
  file resources on every outcome, as does failed CORS processing.

## Alternatives

- Readiness polling outside the pool: removes the thread per idle connection,
  but needs platform-specific code on Windows. It remains the next step if 128
  connections are not enough.
- Raising `max_workers`: also raises handler concurrency, which applications
  size their resources against.

## Consequences

- Stalled peers can exhaust the server only by holding all connection threads.
- Handlers still run at most `max_workers` at a time. Stream callbacks, file
  transfer and upgraded WebSocket sessions run outside that bound, so stream
  callbacks must tolerate more concurrency than before.
- Waiting for a handler slot counts against the request deadline; the runtime
  polls the bounded semaphore so request cancellation and deadline expiry are
  observed even while all handler slots are occupied.
- A server now creates at least 128 threads. In one Windows measurement the
  idle demo had 52 MiB private bytes. Windows bounded socket I/O is handled by
  direct overlapped AFD requests (ADR-0067), not a guard thread per read.

## Migration / rollback

Set `connection_threads = 1` to make the pool `max_workers` threads again. The
`release` field defaults to `null`, so borrowed files behave as before.
