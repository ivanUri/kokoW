# ADR-0011: Route completeness and explicit CORS policy

- Status: accepted
- Date: 2026-12-19
- Scope: `src/routing`, `src/http/cors.zig`, `src/core/application.zig`

## Context

The router had static and parameter segments but no safe way to capture a
resource suffix, reverse-generate a named URL, or answer browser preflight
requests consistently. CORS also needs an explicit application policy rather
than permissive global defaults.

## Decision

- A trailing `*name` segment captures one or more remaining path segments.
- Route names are validated and unique; `App.urlFor` generates only safe path
  values and rejects missing or injection-prone parameters.
- Resolution ranks static segments above parameters and parameters above
  wildcards; ambiguity validation still rejects equal route shapes.
- A matching `OPTIONS` request receives `204` and an `Allow` header, including
  implicit `HEAD` and `OPTIONS` where applicable.
- `CorsPolicy` requires explicit origin/method/header configuration. Preflight
  checks origin, requested method and requested headers before adding CORS
  response headers. Wildcard origins cannot enable credentials.

Path decoding and dynamic route registration remain outside this batch.

## Consequences

API consumers get deterministic route precedence and browser preflight behavior
without a second route table. Applications still own origin trust, proxy
topology, policy selection and route registration lifecycle.

## Migration and rollback

Existing `Route` literals remain valid. Add `name` for reverse generation and
call `App.withCors` when an API needs CORS. Removing the policy restores the
previous response behavior; removing wildcard/named metadata leaves ordinary
routes unchanged.
