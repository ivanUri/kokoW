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

The composition path now has an explicit builder boundary:

```text
Builder → module graph + typed services + route groups + lifecycle
        → validate/freeze → Runtime owner → App dispatch
```

Optional build path: pinned Koko IDL -> validation -> generated declarations ->
typed HTTP adapter -> application handler. Compiler code never enters the default
runtime. The optional Koko WebSocket adapter belongs at the transport boundary;
KokoB is an optional application storage dependency, not a core requirement.

Database integration follows the same boundary: an application-owned vendor
`Driver` feeds the `database.Database` pool/lease/transaction contract, which
is installed as a typed service and lifecycle resource through the builder.

## Modules

- src/http/: native request/response value types, raw target validation, JSON,
  HTTP/1 framing and multipart contracts.
- src/routing/: path grammar, parameter extraction, ambiguity checks, compiled
  route ordering and reverse URL generation.
- src/core/application.zig: route resolution, global and route-scoped
  middleware, generic error mapping and typed service access through Context.
- core/config.zig: bounded application composition settings.
- core/builder.zig: startup composition and Runtime ownership.
- core/module.zig: dependency validation and ordered module configuration.
- src/services/registry.zig: typed, non-owning service registry.
- core/lifecycle.zig: deterministic startup and reverse shutdown hooks.
- src/runtime/server.zig: bounded HTTP/1 transport adapter using standard
  library primitives, worker-pool admission, deadlines and shutdown drain.
- src/root.zig: stable entry point exposing the public library API and
  high-level composition helpers.

## Ownership and routing

`App.init` borrows immutable route and middleware tables for its lifetime.
`ApplicationBuilder.build` transfers ownership of allocated tables to `Runtime`
and freezes module/service/lifecycle registration. A service is a pointer owned
by the application; KokoW does not construct or destroy it. Multiple runtimes
can coexist in one process because the framework has no global mutable service
or application state.

Routing
prefers the matching path with the most literal segments for the requested method;
ambiguous equal-score overlapping routes of the same method are rejected during
initialization. An explicit HEAD route takes precedence over GET fallback. An
unmatched path produces 404; a recognized path with another method produces 405
and an Allow header. Middleware wraps matched handlers only, in declaration
order. Route groups compose literal prefixes and route middleware at comptime;
global middleware runs before route-scoped middleware. Each middleware invokes
Next at most once or returns its own response.

Path normalization decodes only RFC3986 unreserved bytes; reserved delimiters
such as `%2F` remain encoded so route boundaries cannot change. Bounded query
parsing is available as an explicit routing API, while richer query decoding
remains application-owned. Applications must still validate parameters before
using them as paths or identifiers.

The transport receives a complete HTTP head in a fixed 16 KiB buffer, rejects
ambiguous framing and unsupported encoding/upgrades, copies target and headers
before body reads, and enforces a configurable body byte budget (default 1 MiB).
Responses use a bounded header list and reject control bytes or application
overrides of connection/framing headers. The request arena owns transient
allocations through final response write. Handler failures are converted to an
opaque 500 response. No request data is logged by default.

Each connection serves requests sequentially within a bounded keep-alive
budget, while accepted connections run through the bounded worker pool. HEAD
body elision and HTTP framing are handled by the HTTP/1 subsystem. Invalid
heads that cannot be parsed are closed, not passed to handlers. Read/write and
shutdown deadlines, cancellation and queue admission are runtime options;
native TLS/QUIC and HTTP/2 remain edge/application deployment concerns.

## Performance and security rules

- Prefer measured hot-path changes over speculative abstractions.
- Keep the dispatch/transport boundary independently testable.
- Never introduce a second hidden copy of the browser or IDL runtime.
- No unbounded body, header list, route parameters or middleware recursion.
- Do not treat a successful compile or loopback smoke test as production safety.
- Preserve request lifetimes across errors and cancellation, and never expose
  untrusted bytes through response headers.
- Do not expose the demo to untrusted public traffic until P0 exit gates pass.
