# ADR-0058 - Template root scope resolution and bounded search

- Status: Accepted
- Date: 2026-12-22
- Scope: `src/web/template.zig`, `tests/compile_fail`, `tests/integration`

## Context

The template compiler already tracked lexical loop depth, but an unqualified
field not matching a loop binding incorrectly fell back to the innermost
binding type. A root model field referenced inside a nested loop could
therefore fail to compile or resolve against the wrong type. The compile-time
scanner also used a byte-by-byte search even though Zig provides a bounded
substring search primitive.

## Decision

Resolve an unshadowed template path against binding depth zero, while keeping
the nearest matching loop binding for shadowed names. Replace the custom
byte-by-byte `findFrom` loop with `std.mem.indexOfPos`; retain the existing
explicit compiler quota for the full typed program rather than raising a new
quota for every static scan. Add a three-level root/outer/shadowing regression,
an unknown nested-field compile-fail fixture and stream lifecycle integration
coverage for HEAD and writer failure.

## Alternatives

- Always use the innermost binding for unknown names: rejected; it makes root
  model access depend on nesting and can report a misleading type error.
- Resolve all names from root: rejected; it breaks lexical shadowing.
- Increase evaluation quota for the search loop: rejected; algorithmic work is
  bounded more directly by the standard library search implementation.
- Add a second renderer for nested scopes: rejected; the existing renderer and
  depth contract are sufficient once resolution is corrected.

## Consequences

Root fields remain available at any loop depth, nearest loop bindings still
shadow them, and invalid paths fail at compile time with source coordinates.
The scanner keeps the same HTML security state machine and public API. Stream
owners are verified to release once when HEAD skips the writer and when writer
failure occurs before body emission.

## Migration and rollback

Valid templates gain the intended root-scope behavior; templates that relied on
the previous erroneous fallback cannot be considered supported. Rollback would
restore the old resolver/search implementation and remove the new regressions,
but would reopen the correctness defect.
