# Opaque credentials and browser sessions

KokoW offers the existing `security.auth.Guard` for arbitrary identity
providers and an optional dependency-free `security.credentials` provider for
process-local bearer/API-key and cookie session authentication.

```zig
const creds = w.security.credentials;
var entries: [128]creds.Entry = undefined;
var store = try creds.Store.init(&entries);
var policy = creds.Policy{
    .store = &store,
    .kind = .bearer,
    .now_ms = monotonicMilliseconds, // application callback returning u64
};
try builder.provide(creds.Policy, &policy);
// In route descriptors: .middleware = &.{creds.requireBearer}
// For browser routes: .middleware = &.{creds.requireSession}
```

After independently authenticating the caller, issue a credential with
`try store.issue(io, .bearer, "alice", monotonicMilliseconds(), 60_000)`.
The returned token is a 64-character lowercase hex string; the client sends it
as `Authorization: Bearer <token>`. Never transmit credentials in a URL or log.

For browser flows issue kind `.session` instead. Set the cookie from
`try creds.sessionCookie(request_allocator, issued.token, 60)` using a
Set-Cookie header; send the separate `issued.csrf.?` token in the same-origin
login response with Cache-Control: no-store. The browser sends the HttpOnly
cookie automatically over HTTPS, and JavaScript sends the CSRF token in
`X-CSRF-Token` on non-safe methods. Never use a safe method for a mutation.
Set a restrictive CORS policy (do not permit untrusted credentialed origins).
Protect the login endpoint itself against login CSRF and abuse. Logout first
revokes the token with `store.revoke` and sets `creds.clear_session_cookie`.

The policy's optional authorize callback sees the authenticated principal;
for route-specific role rules use downstream middleware. On missing, invalid,
expired or revoked credentials the request is rejected before the handler.
Successful protected handler responses always use Cache-Control: no-store.
Invalid CSRF and denied authorization give 403. Missing configuration gives
500, not a bypass.

Entries contain hashes, not raw tokens; the fixed-capacity store never evicts
a live credential, and freed/expired slots can be reused. Store and backing array
must outlive the runtime; do not copy the active store. Use one monotonic clock
for issuance and verification, and keep cookie max-age within the server TTL.
Use a bounded rate limit on login and issuance. Revocation is not a rollback
of in-flight work. All credentials become invalid on restart; multi-instance
sessions, password hashing/identity federation and distributed storage remain
application integrations. Do not use this provider as a password verifier.
