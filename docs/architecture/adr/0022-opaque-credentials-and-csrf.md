# ADR-0022: Bounded opaque bearer and browser session credentials

## Context
The generic auth guard delegates credential parsing and verification to an
application callback. Applications need a ready-to-use native provider for
API keys and browser sessions without importing an identity service.

## Decision
Add an optional `security.credentials.Store` backed by caller-owned fixed
capacity entries. Issue 256-bit OS-random opaque credentials, retain only
SHA-256 digests, compare digests with the standard library constant-time
primitive, and require a nonzero lifetime on a common monotonic clock.
Explicit revocation and expiry prevent further authentication; a full table
rejects issuance. Copy bounded principal bytes into the request arena before
calling middleware/handlers. No additional dependency or transport import.

Provide strict bearer parsing, host-only `__Host-` session cookies with
Secure/HttpOnly/SameSite=Lax and independent synchronizer tokens required on
all methods except GET, HEAD and OPTIONS. Reject duplicate credentials and
duplicate CSRF headers. A session token cannot authenticate a bearer route,
and vice versa. The same policy can explicitly choose a route's credential
kind via requireBearer or requireSession.

## Alternatives
JWT would require signature/algorithm/issuer/audience validation, key
management and a separate revocation solution. Persistent sessions require
an application storage and multi-process invalidation policy. Neither is
required for this optional process-local adapter.

## Consequences
Applications authenticate the user before issuance, protect the login endpoint,
serve via HTTPS, return the CSRF token over a same-origin no-store response,
and never perform mutations using safe methods. They revoke the credential on
logout and clear the cookie. Expiry is checked at authorization time; in-flight
operations are not rolled back by revocation. Session lifetime is process-local;
restart invalidates it. Password hashing, identity federation, persistent
sessions and distributed revocation remain separate work.

## Migration and rollback
Existing generic guards remain unchanged; opt in per route. Remove the new
middleware and store registration to restore the old application-owned flow.

## Status
Accepted.
