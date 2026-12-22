# KokoW minimal starter

Use Zig 0.17.1. Node.js 22.18 or newer is needed only for optional contract generation.

```sh
zig build run
```

Open <http://127.0.0.1:8080/health>. Use `zig build run -- 9000` for a
different port. Run `zig build test` in another terminal.

## Where to edit

- `src/main.zig`: process startup.
- `src/config.zig`: local port selection.
- `src/app.zig`: register routes and compose application services.
- `src/routes/`: HTTP handlers. Start with `health.zig`.
- `src/tests/`: request/response tests.
- `contracts/`: IDL signatures and HTTP mappings (optional examples; not wired to the handwritten health route).
- `generated/`: exported artifacts; regenerate with `zig build generate` rather than editing them.

Add application features under `src/` as needed. Keep business rules
independent of HTTP handlers when a feature grows.
