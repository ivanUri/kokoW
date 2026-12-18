# KokoW threat model

## Scope

This batch covers the dispatch and current HTTP/1 adapter plus the generic
fail-closed authentication/authorization boundary, not TLS, credential
providers, sessions or a public deployment profile.

## Assets and trust boundaries

- Untrusted client bytes enter through the HTTP head, headers, target and body.
- Application state and service pointers are trusted application-owned values.
- The request arena is a bounded lifetime boundary between transport and handler.
- Embedded static assets are build-time trusted inputs.

## Existing controls

- Target length and syntax validation; no implicit URL decoding.
- Bounded headers, route parameters, middleware count and request body.
- Ambiguous framing, unsupported transfer encoding and upgrades are rejected.
- Header names/values are checked before response serialization.
- Reserved framing headers cannot be injected by handlers.
- Taskboard uses CSP, `nosniff` and `no-store` headers.
- Handler failures become opaque 500 responses.

## Known gaps

| Threat | State | Required next evidence |
|---|---|---|
| Slow clients / resource exhaustion | MISSING | Deadline, cancellation and concurrent connection tests |
| TLS and certificate policy | DEFERRED | Transport adapter contract and integration tests |
| Authentication / authorization boundary | IMPLEMENTED | `security.auth` 401/403 and absent-policy fixtures |
| Concrete identity, credential and session policy | DEFERRED | Bearer/API-key/session provider, password hashing and replay/session tests |
| CSRF, session and cookie policy | DEFERRED | Security module design and regression tests |
| Rate-limit admission boundary | IMPLEMENTED | Fixed-capacity per-key window and stable 429/Retry-After fixtures |
| Distributed rate limiting and abuse telemetry | DEFERRED | Shared-store coordination, trusted key source and load evidence |
| Request smuggling across keep-alive/chunking | BLOCKED | Implement and fuzz persistent/chunked transport first |
| Path traversal in file/static modules | DEFERRED | Canonicalization and hostile path fixtures |

The framework provides an enforcement boundary, not a credential provider:
applications still own identity verification, password hashing, sessions,
TLS and the production-security profile.
