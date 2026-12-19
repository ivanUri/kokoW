# ADR-0024: Native lifecycle, WebSocket upgrade and borrowed-file responses

## Context
Shutdown timeout was configuration only, accepted keep-alive connections
could block drain indefinitely, and the post-upgrade WebSocket adapter had
no native HTTP entry path. Static embedded files could not serve large
already-open downloads.

## Decision
A per-server DrainControl tracks queued and active connection owners under
one mutex. Stop admission, mark drain, finish current responses without
starting another keep-alive request, then at the configured deadline cancel
tokens and socket operations and dispose queued tasks. Join workers before
freeing application state. The process-global optional ProcessSignals bridge
stores only an atomic flag in the OS callback; a normal thread requests the
controller. Restore previous POSIX/Windows console handlers on deinit.

HTTP validates WebSocket handshake facts and an explicit per-route response
policy (origin, selected offered subprotocol, no body). Application
authorization middleware runs before 101; rejected or completed upgrades
never return to HTTP parsing. std.http generates the handshake and hands
the original buffered I/O to the optional pinned Koko WebSocket engine,
which owns frame state, masking, automatic control replies and bounds.
No extension negotiation is advertised. Retain dependency-free HTTP default.

Use a borrowed regular-file handle and explicit size limit for downloads.
The runtime sends a known length using fixed positional reads; HEAD sends
metadata only. One byte range is supported; invalid or multi-range requests
return 416 and If-Range falls back to the full representation. No request
path is translated to a disk path.

## Alternatives
Killing arbitrary worker threads is unsafe for allocators and transactions.
A full native TLS stack and dynamic filesystem confinement are separate
transport/integration projects, not implemented by these contracts.

## Consequences
An uncooperative handler or unsupported I/O backend may outlive the drain
budget: a supervisor must enforce an outer termination deadline. Process
signal ownership is explicit and single-instance; Windows service-manager
stop requires a custom controller callback. WebSocket sessions consume a
worker, and must use finite socket timeouts; scheduled heartbeat/reconnect
and compression negotiation are not part of the blocking adapter. File
handles must remain open and contents immutable through serialization;
read failures terminate the connection, not replay/truncate silently.

## Migration and rollback
Existing normal HTTP and generic Guard/Response.stream APIs are unchanged.
Opt into runWithSignals, Response.websocket or web.files.Download as needed.
Remove explicit registrations to roll back without changing route tables.

## Status
Accepted.
