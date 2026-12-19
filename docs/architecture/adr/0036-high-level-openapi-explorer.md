# ADR-0036: High-level OpenAPI explorer mounting

Status: Accepted

## Context

KokoW already has a bounded, same-origin Swagger UI integration in
`src/web/api_docs.zig`, but high-level applications had to register all of its
routes manually. That made a supported developer-experience feature needlessly
low-level while leaving the production-safe default implicit.

## Decision

Add `kokow.mountApiDocs(app, comptime options)` to the stable root facade. It
uses the existing `web.api_docs.handler` and registers exactly the six
documented GET paths on the high-level application. Keeping the helper at the
root avoids adding a forbidden `core -> web` dependency. The OpenAPI document
and browser assets remain compile-time supplied and owned by the application
binary. No docs routes are registered unless the application explicitly calls
the helper.

## Alternatives

- Reimplement Swagger/OpenAPI serving in `high_level.zig`: rejected because it
  would duplicate the web subsystem.
- Enable docs automatically in development: rejected because build mode is
  not a reliable security boundary and accidental exposure is unacceptable.
- Add a runtime asset store: rejected because the existing bounded static
  asset handler already provides deterministic ownership.

## Consequences

High-level applications can expose local API documentation with one call, and
production remains docs-free by default. The helper can fail while registering
routes if the builder cannot accept another route; the canonical builder still
owns all route storage and cleanup.

## Migration / rollback

No existing API or wire behavior changes. Existing manual mounting remains
compatible. Removing the call disables the explorer; no persisted state is
affected.
