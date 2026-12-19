# ADR-0033: High-level route groups

Status: Accepted

## Context

The high-level `Application` facade exposed individual HTTP method helpers, but
users still had to construct low-level `Route` values to combine a URL prefix,
scoped middleware and named-route metadata. That made the ergonomic API less
consistent than the low-level routing contract and encouraged application code
to bypass the facade.

## Decision

Add `Application.group(prefix, middleware)` and a public `RouteGroup` facade.
The group is compile-time metadata backed by the existing `routing.Group`; its
helpers forward immutable routes to the same `ApplicationBuilder`. Add named
helpers for each HTTP method on both `Application` and `RouteGroup`.

## Alternatives

- Keep requiring callers to construct `Route` values: rejected because it
  exposes low-level composition for a common high-level operation.
- Add a second runtime router for groups: rejected because it would duplicate
  routing ownership and introduce dispatch divergence.
- Allocate and concatenate route paths at runtime: rejected because static
  route metadata already has a deterministic compile-time representation.

## Consequences

- Common module registration becomes concise while using the existing router,
  middleware chain and route index with no second implementation.
- Group suffixes remain compile-time strings, so route ownership and failure
  behavior are unchanged.
- Dynamic route generation remains a low-level/application concern and is not
  silently introduced into the deterministic route table.

## Migration / rollback

Existing `Application` and low-level `Route` APIs remain source-compatible.
Consumers can adopt `Application.group` incrementally. Rollback is limited to
removing the facade methods and ADR; no persisted or wire-level state changes.
