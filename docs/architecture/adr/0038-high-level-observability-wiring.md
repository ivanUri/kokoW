# ADR-0038: High-level observability wiring and metrics endpoint

Status: Accepted

## Context

KokoW already had transport-neutral request hooks, traceparent propagation and
process-local atomic metrics, but the high-level application API could not
attach those hooks to `Application.run` or expose the counters over HTTP.

## Decision

Allow `core` to import the transport-neutral `observability/events.zig`
contract. `Application.withObservability` accepts an application-owned hook;
`Application.withMetrics` supplies a framework-owned hook wrapper for the
canonical counters. The stable root helper `mountMetricsEndpoint` registers a
bounded Prometheus-compatible `/metrics` response and connects the same
counters to the high-level runtime.

This is a one-way implementation dependency: observability events contain no
core import, listener, socket, request body or business state. The runtime
continues to own request instrumentation; core only forwards the borrowed
configuration to `runtime.server.Options`.

## Alternatives

- Add a second metrics counter implementation in `core`: rejected because it
  would split the source of truth.
- Make `/metrics` implicit: rejected because production exposure must be an
  explicit application decision.
- Import the runtime server into observability: rejected because event and
  metrics contracts must stay transport-neutral.

## Consequences

High-level applications can opt into request metrics and expose a stable,
bounded text endpoint without manually constructing server options. Durable log
delivery, trace export and alerting remain application/deployment-owned;
bounded structured request formatting is documented separately in ADR-0040.
Applications must keep the hook and metrics owners alive for the runtime
lifetime.

## Migration / rollback

Existing low-level `runtime.server.Options.observability` callers remain
compatible. Applications can adopt `withMetrics`, `withObservability` and
`mountMetricsEndpoint` independently. Removing the helper calls disables
metrics collection or endpoint exposure without changing request routing.
