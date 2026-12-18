# ADR-0010: Operational core instrumentation and health state

- Status: accepted
- Date: 2026-12-19
- Scope: `src/observability`, `src/runtime`, request/context metadata

## Context

Production operators need correlation, status and latency signals on every
request, while the framework must not accidentally export query tokens,
authorization headers or request bodies. Service managers also need a stable
readiness transition while the listener and worker pool start or drain.

## Decision

Add `observability.Hooks`, process-local atomic `Metrics` and runtime
`health.State`:

- each instrumented request receives a monotonic `req-*` ID;
- `x-request-id` is emitted by the runtime and handler attempts to override it
  are rejected as reserved framing metadata;
- request records contain only ID, method, normalized path, validated trace
  identifiers, status and monotonic duration;
- W3C `traceparent` version 00 is validated without allocation and its trace
  and span identifiers are propagated into the request context;
- metrics count requests, status classes, total duration, accepted/active
  connections, queue depth, queue rejection and timeouts without retaining
  request data;
- health transitions are `starting`, `ready`, `draining`, `stopped` or
  `failed`, and are safe to read concurrently.
- liveness/readiness response helpers return opaque text and `503` while the
  state is unavailable, leaving route registration to the application.

The runtime borrows hooks and health state. It does not install a logger,
export metrics, create tracing spans, configure alerts or register public
health routes.

## Consequences

Applications receive a deterministic instrumentation seam and can build
redacted structured logs or exporters around it. Deployment code still owns
sink backpressure, retention, tracing propagation, alerts and probe routing.

## Migration and rollback

Set `server.Options.observability` and/or `server.Options.health` when serving.
Existing applications are unchanged when both remain null; removing those
options disables the new runtime metadata and state reporting.
