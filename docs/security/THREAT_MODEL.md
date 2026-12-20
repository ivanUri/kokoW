# KokoW threat model

## Scope

This batch covers the dispatch and current HTTP/1 adapter plus the generic
fail-closed authentication/authorization boundary and optional process-local
opaque credentials, not TLS, password verification or a public deployment profile.

## Assets and trust boundaries

- Untrusted client bytes enter through the HTTP head, headers, target and body.
- Application state and service pointers are trusted application-owned values.
- The request arena is a bounded lifetime boundary between transport and handler.
- Embedded static assets are build-time trusted inputs.

## Existing controls

- Target length and syntax validation with normalization limited to
  unreserved path bytes.
- Bounded headers, route parameters, middleware count and request body.
- Ambiguous framing, unsupported transfer encoding and upgrades are rejected.
- Header names/values are checked before response serialization.
- Reserved framing headers cannot be injected by handlers.
- The public asset manifest emits `nosniff` and defaults to `no-store`.
  The example OpenAPI explorer applies its own CSP.
- Handler failures become opaque 500 responses.

## Known gaps

| Threat | State | Required next evidence |
|---|---|---|
| Slow clients / resource exhaustion | IMPLEMENTED | Native deadline and failure-path checks on target backends, including the two Windows skips |
| TLS and certificate policy | DEFERRED | Transport adapter contract and integration tests |
| Authentication / authorization boundary | IMPLEMENTED | `security.auth` 401/403 and absent-policy fixtures |
| Concrete bearer/API-key/session policy | IMPLEMENTED | Expiry, revocation, duplicate credential and kind-isolation tests; password verification and distributed identity remain deferred |
| CSRF, session and cookie policy | IMPLEMENTED | Host-only Secure/HttpOnly cookie and synchronizer token on unsafe methods; login protection and CORS policy application-owned |
| Rate-limit admission boundary | IMPLEMENTED | Fixed-capacity per-key window and stable 429/Retry-After fixtures |
| Distributed rate limiting and abuse telemetry | DEFERRED | Shared-store coordination, trusted key source and load evidence |
| Request smuggling across keep-alive/chunking | BLOCKED | Implement and fuzz persistent/chunked transport first |
| Path traversal in embedded static manifests | IMPLEMENTED | Exact registered URLs, traversal/encoded separator regression; runtime file-serving confinement remains deferred |
| Multipart hostile input | IMPLEMENTED | Bounded buffered parser, malformed/truncated inputs; application must validate filename, content and quotas |

The framework provides an optional process-local opaque credential provider.
Applications still own initial identity verification, password hashing, persistent
sessions, TLS and the production-security profile. See [Security](../SECURITY.md).
