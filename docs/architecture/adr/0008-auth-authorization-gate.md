# ADR-0008: Fail-closed authentication and authorization gate

- Status: accepted
- Date: 2026-12-19
- Scope: `src/security/auth.zig`, middleware/service boundary

## Context

The framework had a security policy extension point but no standard way to
place authentication and authorization before a handler. Applications need a
consistent fail-closed result while retaining ownership of credential parsing,
token verification, identity storage and authorization rules.

## Decision

Add `security.auth.Guard` and the `security.auth.require` middleware. A guard
provides callbacks for authentication and optional authorization. The middleware
resolves the guard from the typed application service registry:

- no registered guard is a server configuration error and returns 500;
- missing or invalid credentials return 401 with a challenge;
- a failed authorization callback returns 403;
- only an authenticated and authorized principal reaches the next handler;
- the request context exposes the borrowed principal subject for downstream
  handlers.

KokoW does not choose bearer/session/API-key formats, password hashing,
identity providers or credential storage. Those remain application adapters
behind the callback contract.

## Alternatives considered

1. Put token parsing in the router: rejected because identity policy is not
   route matching and would couple routing to credential formats.
2. Make missing policy allow requests: rejected because secure routes must fail
   closed when composition is incomplete.
3. Store a global mutable current user: rejected because request identity must
   remain scoped to the borrowed request context and service ownership model.

## Consequences

Applications get stable 401/403 behavior and a tested middleware seam without
introducing a credential dependency into the runtime. A production application
still must provide a real verifier, secret/key rotation, session policy and
authorization model.

## Migration and rollback

Existing applications are unchanged until they register a `Guard` and add the
`require` middleware. Rollback is removing that middleware from composition;
the core routing and transport boundaries are unaffected.
