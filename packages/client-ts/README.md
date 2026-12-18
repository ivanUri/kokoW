# TypeScript client package

The package contains deterministic artifacts generated from a versioned KokoW
HTTP mapping. The current proof is `generated/echo.ts` plus `openapi.json`.

Regenerate and verify from the repository root:

```sh
node tools/codegen/openapi-client.ts \
  --input examples/koko-api/contracts/echo.http.json \
  --openapi packages/client-ts/openapi.json \
  --client packages/client-ts/generated/echo.ts
node tools/codegen/check.ts
node tools/codegen/client-check.ts
```

The package is optional tooling and never enters the native Zig runtime.
