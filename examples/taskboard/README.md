# Taskboard

A minimal standalone web application using the KokoW package as its only
framework dependency. The native server embeds the HTML, CSS and compiled TypeScript
assets, so one executable serves the page and its JSON API on the same origin.

## Run (Zig 0.17.1 and Node.js 24)

From the repository root:

```sh
cd examples/taskboard
zig build
zig build run -- 8081
```

Open http://127.0.0.1:8081. Create tasks, mark completed, filter and delete them.
Reloading the page reads the current backend state, not browser storage.

The application is composed through `ApplicationBuilder`: the task module is
registered by `src/main.zig`, its `Store` is provided as a typed non-owning
service, and `/api` plus `/api/tasks` are compile-time route groups. The
business rules remain in the task module/model, not in KokoW.

| Method | Path | Description |
|---|---|---|
| GET | / | App UI |
| GET | /health | Readiness |
| GET | /api/tasks | List |
| POST | /api/tasks | Create, JSON `{"title":"Read docs"}` |
| PATCH | /api/tasks/:id | Update, JSON `{"done":true}` |
| DELETE | /api/tasks/:id | Delete |

## Verify

```sh
zig build test
zig build
node smoke.ts
# Optional strict frontend/tooling typecheck and browser integration test:
npm ci --ignore-scripts
npm run typecheck
npx playwright install chromium --only-shell
npm run browser
```

The optional browser test also supports a pre-installed browser via the
`CHROMIUM_PATH` environment variable.

## Boundaries

The frontend is HTML/CSS and TypeScript (`src/web/app.ts`). The Zig build
invokes a small Node 24 script to strip erasable TypeScript syntax into cached
JavaScript, then embeds that asset. No npm install is required for the normal
build or HTTP smoke test; npm dependencies are optional development tools
(locked TypeScript and Playwright). The single executable needs no Node runtime.
Taskboard depends on the local KokoW package through its own `build.zig.zon`.
No mock API or browser persistence is used. State lives in memory and resets
when the server exits; at most 128 tasks and 200 UTF-8 bytes per title, with a
4 KiB HTTP body cap. The server binds only to localhost; it has no accounts,
database, TLS, or concurrent serving. The example is not production-ready.
Task endpoint signatures are still handwritten; generated Koko IDL HTTP
bindings are a future framework milestone.
