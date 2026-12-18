# KokoW code generation adapters

Koko IDL owns parsing and compiler semantics. This directory may contain only
KokoW HTTP-mapping adapters and templates; it must never duplicate the IDL
compiler.

The version-1 adapter is generated with:

```sh
node tools/codegen/http-mapping.ts \
  --input examples/koko-api/contracts/echo.http.json \
  --output echo.http.generated.zig
```

The generated module imports the pinned Koko IDL output and exposes typed
`routes(.{ handler_a, handler_b })` adapters in mapping order. A
single-operation mapping also exposes `route(native)`. Generated files are
build artifacts and must not be edited or committed. Run
`node tools/codegen/check.ts` to verify that the generator is deterministic.
Run `node tools/codegen/client-check.ts` to exercise the generated client
against a deterministic fetch double.

For JSON request operations, `request_fields` declares `required` and an
optional `default_json`. The generated adapter normalizes those values and
returns stable structured 400 errors for invalid input.
