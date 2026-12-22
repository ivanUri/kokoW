# ADR-0057 - Single query decoding and copy-safe inline storage

- Status: Accepted
- Date: 2026-12-22
- Scope: `src/routing/path.zig`, `src/http/form.zig`, `koko-app/src/modules/items/dto.zig`

## Context

KokoW decodes URL query components at the routing boundary and exposes the
result through `Context.query`. The Koko application then decoded the filter a
second time, changing literal plus/percent values and corrupting Unicode or
encoded delimiters. Separately, `QueryParams` and `Form` stored slices into
their own inline arrays; copying either value left the copy's slices pointing
at the original value.

## Decision

The routing boundary is the only URL query decoder. Application DTOs consume
decoded bytes, validate them and copy only the bounded filter into their own
value-owned buffer. `QueryParams` and `Form` store `(start, len)` ranges and
resolve them against their current inline storage. Parsers reset state before
validation and clear lengths on every error so a failed reuse exposes neither
partial nor stale records. Range access checks bounds before slicing.

## Alternatives

- Decode in each DTO: rejected; it duplicates protocol semantics and causes
  double decoding.
- Keep raw slices in self-referencing structs: rejected; ordinary Zig copies
  are value copies and cannot retarget internal pointers.
- Heap-allocate maps or strings: rejected; bounded inline ownership is enough
  and avoids an unnecessary request allocation.
- Preserve partial parser output on error: rejected; callers could accidentally
  observe stale data after reusing a value.

## Consequences

`QueryParam.name/value` and `Form.Field.name/value` are ranges rather than
borrowed slices; callers should use `get` for decoded field values. Copies of
parsed values remain self-contained, while values returned by `get` are still
borrowed from the specific owner and must not cross request lifetimes. The
application filter contract now preserves literal `+`, `%`, spaces, Unicode
and encoded delimiters.

## Migration and rollback

No generated IDL or public HTTP wire shape changes. Code that inspected the
internal metadata arrays directly must use the stable lookup methods; the
framework root continues to export `QueryParams` and `Form`. Rolling back the
application fix would reintroduce double decoding; rolling back ranges would
reopen the copy-safety defect.
