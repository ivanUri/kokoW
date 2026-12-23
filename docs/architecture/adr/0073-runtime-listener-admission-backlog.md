# ADR-0073: Size the listener admission backlog from runtime capacity

## Status

Accepted. Implemented in KokoW `0ab112b`.

## Context

The Windows Performance Lab reproduced intermittent `connect ETIMEDOUT` at
256 concurrent keep-alive clients. The baseline listener always called
`listen(..., std.Io.net.default_kernel_backlog)`, which is 128 in Zig 0.17.1.
The same workload configured 128 connection threads and a queue capacity of
256. The server therefore exposed a pending-connection budget smaller than the
runtime's own accepted-connection budget.

The baseline run at `36caf49` had 51 client connect timeouts in repeat 3 of
`256` concurrency with a 2-second warm-up. There were no HTTP, queue or
response-validation failures. The benchmark's `http.plaintext` route returns a
16-byte response; its 1 MiB `--payload` value is an input-size parameter and
does not measure a 1 MiB response. A direct `/render/size/1048576` probe was
run separately after the fix.

## Decision

`serveWithShutdown` derives the listener backlog as
`max(128, connection_threads + queue_capacity)`, saturating at `u31` max. The
listener module accepts this explicit backlog while retaining `listen()` as a
standard-backlog wrapper for callers without a runtime admission policy.

The change does not alter connection-thread count, handler slots, queue
capacity, socket buffers, response ownership or timeout policy. It only lets
the kernel hold the pending connection burst that the existing runtime is
already configured to admit.

## Alternatives

- Increase `connection_threads`: rejected because it increases idle thread
  cost and changes the concurrency/resource model.
- Increase `max_workers`: rejected because it changes application handler
  concurrency and downstream resource pressure.
- Increase the backlog to an arbitrary fixed value: rejected because the
  runtime already has explicit connection and queue budgets that provide a
  deterministic bound.
- Replace the accept loop with readiness polling: deferred; the reproduced
  failure is fixed at the admission boundary without an architecture rewrite.

## Consequences

- A burst up to the existing connection-thread plus queue budget can wait in
  kernel admission instead of timing out before the accept loop observes it.
- The queue remains bounded and queue-full connections are still rejected by
  the existing ownership path.
- Operating systems may clamp the requested backlog; the runtime does not
  claim a larger effective OS queue than the platform provides.
- The focused same-environment benchmark changed from 51 connect timeouts to
  zero across three repeats. The full baseline remains `INCONCLUSIVE` because
  no verified cross-commit baseline was supplied.

## Migration / rollback

No application configuration changes are required. Rollback restores the
previous `listening.listen(address)` call in `serveWithShutdown` and removes
the explicit backlog overload. The listener's default wrapper remains
available for integrations that need the old standard backlog.
