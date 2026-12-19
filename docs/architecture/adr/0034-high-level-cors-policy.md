# ADR-0034: High-level CORS policy configuration

Status: Accepted

## Context

The framework already had a validated CORS policy on the transport-independent
application dispatch object, but the ergonomic `Application` facade had no way
to install it. Users therefore had to leave the high-level API for a common
HTTP boundary concern.

## Decision

Add `Application.withCors(policy)` and expose `CorsPolicy` from the stable root
facade. The high-level builder validates the policy at registration time and
applies the existing `App.withCors` implementation to the immutable runtime
after the canonical builder has transferred ownership.

## Alternatives

- Reimplement CORS in `high_level.zig`: rejected because it would duplicate
  protocol behavior.
- Add CORS as global middleware: rejected because preflight and response
  decoration already belong to the HTTP application boundary.
- Require low-level `App` construction: rejected because it defeats the
  high-level facade's safe-default goal.

## Consequences

High-level applications can configure CORS without changing routing/runtime
ownership. Invalid policies fail during application configuration, and existing
low-level callers remain source-compatible.

## Migration / rollback

No existing API changes. Applications may adopt `withCors` incrementally; the
feature can be removed without changing wire state or persisted data.
