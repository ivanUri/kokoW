# ADR-0048: Native compile-time HTML rendering engine

## Status

Accepted and implemented in the initial P0 batch.

## Context

KokoW already owns transport-neutral Response.html, streaming response
contracts, request Context, embedded asset manifests and caller-owned writers.
Applications still had to concatenate HTML manually, which made escaping,
typed view data, streaming lifetime and repeated parsing the application's
responsibility. A rendering engine must not become a second HTTP server, router
or client-side framework.

## Decision

Add src/web/template.zig as the web subsystem's compile-time template engine.
Template(source, Model) parses source at comptime into bounded operations and
validates field paths, loop element types, optional values, raw HTML and URL
contexts before the application builds. Static fragments are borrowed from the
embedded source; render operations write directly to std.Io.Writer.

The supported language is intentionally small: escaped interpolation, explicit
trusted HTML interpolation, if/else, for, layout slot composition and
component aliases. TrustedHtml is required for raw markup. SafeUrl is required
in href, src and action attributes, and interpolation in script or style
contexts fails at compile time. renderAlloc returns caller-owned bytes;
streaming copies the view value into an allocator-owned stream state.
BodyStream now has an optional one-shot deinitializer, called by Runtime on
normal, HEAD and writer-failure serialization paths.

The API is exported through src/web/root.zig and the stable src/root.zig
facade. It depends only on HTTP response contracts and the standard library;
transport and application dispatch remain outside the web subsystem.

## Alternatives

- Keep manual allocPrint rendering in each application: rejected because it
  duplicates escaping and has no compile-time field contract.
- Parse templates for every request: rejected because it adds request CPU and
  allocation cost for immutable source.
- Add a JavaScript/React/Next-style runtime: rejected because it violates the
  native Zig and no-client-framework scope.
- Put rendering into HTTP or Runtime: rejected because those modules own
  protocol and transport lifecycle, not presentation policy.

## Consequences

Applications get typed, native SSR with direct Writer output and explicit
ownership. Compile-time work and binary code size increase with each template;
the language therefore remains bounded and does not claim zero allocation or
zero-copy dynamic rendering without benchmark evidence. URL policy is
conservative and applications can use explicit trusted values only at a clear
boundary.

## Migration and rollback

KokoW applications can adopt Template incrementally while existing response
and asset APIs remain compatible. The engine is isolated to src/web; rollback
can remove the new module and its public re-exports, restore the optional
BodyStream.deinit field as a no-op-compatible extension, and leave Runtime,
HTTP parsing and routing unchanged. The Koko Web V2 migration is a separate
application commit after this framework commit is pushed and pinned.
