# KokoW api starter

Use Zig 0.17.1. Node.js 22.18 or newer is required for contract code generation during build and test.

```sh
zig build run
```

Open <http://127.0.0.1:8080/health> or
<http://127.0.0.1:8080/openapi.json>. Use `zig build run -- 9000` for a
different port. Run `zig build test` in another terminal.

## Where to edit

- `src/main.zig`: process startup.
- `src/config.zig`: local port selection.
- `src/app.zig`: register routes and compose application services.
- `src/routes/`: HTTP handlers. Start with `health.zig`.
- `src/routes/greeting.zig`: example GET and JSON POST handlers.
- `src/tests/`: request/response tests.
- `contracts/`: IDL signatures and HTTP mappings (used by the native routes).
- `generated/`: exported artifacts; regenerate with `zig build generate` rather than editing them.
- `generated/health.openapi.json`: OpenAPI 3.1 contract document.
- `generated/health.ts`: generated TypeScript SDK for frontend integration.
- `.env.example`: local port configuration (`KOKOW_PORT`).

Add application features under `src/` as needed. Keep business rules
independent of HTTP handlers when a feature grows.
