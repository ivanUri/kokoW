# Architecture

## Product direction

KokoW is a general-purpose native web framework, not just an HTTP router or a
REST API generator. Native application code owns business semantics. Koko IDL
supplies reusable compile-time contracts; HTTP method/path/status mapping belongs
to KokoW. React/Vue or other clients remain independent of the backend.

```
Application handlers
     | typed request/response
KokoW application + middleware
     | immutable route table
KokoW HTTP adapter
     | std.http.Server / std.Io
Operating system
```

Optional build path: pinned Koko IDL -> validation -> generated declarations ->
typed HTTP adapter -> application handler. Compiler code never enters the default
runtime. A future Koko WebSocket integration belongs at the transport boundary;
KokoB is an optional application storage dependency, not a core requirement.

## Modules

- http.zig: native request/response value types, raw target validation, JSON.
- router.zig: path grammar, parameter extraction, ambiguity checks.
- app.zig: route resolution, middleware, generic error mapping.
- server.zig: bounded HTTP/1 transport adapter using standard library primitives.
- root.zig: stable entry point exposing the initial library API.

## Ownership and routing

App borrows immutable route and middleware tables for its lifetime. Routing
prefers the matching path with the most literal segments for the requested method;
ambiguous equal-score overlapping routes of the same method are rejected during
initialization. An explicit HEAD route takes precedence over GET fallback. An
unmatched path produces 404; a recognized path with another method produces 405
and an Allow header. Middleware wraps matched handlers only, in declaration
order. Each middleware invokes Next at most once or returns its own response.

No raw target normalization or percent decoding occurs, and route patterns cannot
contain percent escapes, query strings or empty segments. A slash encoded inside
a parameter stays encoded. Applications must intentionally decode and validate
parameters before using them as paths or identifiers.

The transport receives a complete HTTP head in a fixed 16 KiB buffer, rejects
ambiguous framing and unsupported encoding/upgrades, copies target and headers
before body reads, and enforces a configurable body byte budget (default 1 MiB).
Responses use a bounded header list and reject control bytes or application
overrides of connection/framing headers. The request arena owns transient
allocations through final response write. Handler failures are converted to an
opaque 500 response. No request data is logged by default.

The server intentionally accepts one request per connection and serves
sequentially. HEAD body elision and HTTP framing are handled by std.http. Invalid
heads that cannot be parsed are closed, not passed to handlers. There is no
production deadline, TLS, concurrency or connection admission control yet.

## Performance and security rules

- Prefer measured hot-path changes over speculative abstractions.
- Keep the dispatch/transport boundary independently testable.
- Never introduce a second hidden copy of the browser or IDL runtime.
- No unbounded body, header list, route parameters or middleware recursion.
- Do not treat a successful compile or loopback smoke test as production safety.
- Preserve request lifetimes across errors and cancellation, and never expose
  untrusted bytes through response headers.
- Do not expose the demo to untrusted public traffic until P0 exit gates pass.
