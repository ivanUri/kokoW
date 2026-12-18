# Architecture decisions

## ADR-001 — Keep `App.init` and add a builder

`App.init` is retained for the small, existing API and direct tests. The new
`ApplicationBuilder` is the composition boundary for modules, services and
lifecycle. This gives minimal applications a short path and gives larger
applications an explicit ownership point without breaking existing users.

## ADR-002 — Typed non-owning DI

Services are registered with `provide(comptime T, *T)` and resolved with
`Context.service(T)`. The registry stores a type identity and erased pointer,
but does not construct values, inspect fields, or own deinitialization. This
keeps dependency selection explicit and avoids a runtime reflection container.

## ADR-003 — Compile-time route groups

`group("/api", middleware)` and `nested` compose literal prefixes and scoped
middleware at compile time. Dynamic route registration remains possible through
`Builder.addRoute` during startup. Runtime dispatch sees only the final route
table, so groups do not add hot-path allocation.

## ADR-004 — Module callbacks configure before freeze

Modules declare names and dependencies and receive the builder as an opaque
configuration context. The registry validates missing dependencies and cycles,
then invokes callbacks in dependency order. Once built, routes, services and
module registration cannot be changed.

## ADR-005 — IDL ownership split

Koko IDL continues to own WebIDL parsing, semantics and generated type
primitives. KokoW will own versioned HTTP mapping metadata, route binding,
status mapping and dispatch. KokoW will not embed or reimplement the compiler.
