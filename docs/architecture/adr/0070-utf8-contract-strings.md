# ADR-0070: Generated contracts store strings as UTF-8

## Status

Accepted.

## Context

Newer Koko-IDL revisions generate `DOMString` and `USVString` as `[]const u16`.
The HTTP mapping parses and writes JSON, which is UTF-8, and handlers work with
`[]const u8`. KokoW therefore stayed on an old compiler revision and missed its
fixes.

## Decision

Koko-IDL gains `generate --utf8-strings`. Every KokoW build script, template and
application passes it, and all of them move to the same compiler revision.
Encoding stays a compiler option, so KokoW does not rewrite generated code.

## Alternatives

- Declare `ByteString` in contracts. It is a byte string, not text, and authors
  who write `DOMString` would still get a compile error.
- Convert between UTF-8 and UTF-16 in the HTTP mapping. Lossless, but every
  handler would work with `[]const u16`.

## Consequences

- Contracts and handlers are unchanged.
- A JSON string with a lone surrogate has no UTF-8 form and is rejected as an
  invalid request.
- A project that upgrades the compiler revision by hand must add
  `generate_idl.addArg("--utf8-strings");` to its `build.zig`.

## Migration / rollback

Existing projects keep their own revision and are unaffected. Rolling back
removes the flag and restores revision `1a238fa`.
