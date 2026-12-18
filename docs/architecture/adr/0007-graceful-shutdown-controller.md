# ADR-0007: Listener shutdown and bounded drain controller

- Status: accepted
- Date: 2026-12-19
- Scope: `src/runtime/server.zig`

## Context

The worker pool already supported drain and cancellation of queued tasks, but
the HTTP server's blocking listener accept had no application-facing way to
stop admission. A production process needs to stop accepting new connections
while allowing accepted work to finish.

## Decision

Add an application-owned `ShutdownController` and
`server.serveWithShutdown`. A shutdown request is sticky, closes the listener
to wake a blocked accept call, rejects any connection accepted during the race,
and lets the existing worker pool drain accepted tasks before returning.

The controller is transport-neutral with respect to signal source: an OS
signal adapter, service manager or application control endpoint may call
`request()`. KokoW does not install global signal handlers. Active tasks are
not forcefully interrupted; hard deadline cancellation remains a separate
decision because arbitrary application handlers cannot be safely terminated.

## Alternatives considered

1. Poll the stop flag around `accept`: rejected because a blocked accept would
   delay shutdown indefinitely.
2. Force-cancel worker threads: rejected because Zig cannot safely terminate
   arbitrary handler code or recover its resources.
3. Install process-global signal handlers in the framework: rejected because
   signal ownership belongs to the host application/service manager and must
   remain portable.

## Consequences

Shutdown now has a tested admission-stop and drain path. The application must
wire its platform signal/service event to the controller and configure request
timeouts for bounded active work. No claim is made for a hard kill deadline.

## Migration and rollback

Existing `server.serve` behavior remains source-compatible and uses no
controller. Applications needing graceful stop can migrate to
`serveWithShutdown`; rollback is using `serve` again.
