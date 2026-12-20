# KokoWatch frontend/backend boundary

KokoW is the backend only: native Zig, KokoW runtime, KokoB storage, HTTP
routes and generated contracts live in `koko-app`. The user interface is a
separate Next.js application in `frontend/` and is never linked into the native
executable.

The frontend consumes `koko-app/generated/api.ts`. In the monorepo,
`npm run sync:api` copies the generated client after `zig build generate`.
The checked-in copy allows the frontend to build independently after the
contract artifact has been published.

Browser requests use the Next.js `/api/kokow` server proxy. `KOKOW_API_URL` and
`KOKOW_API_BEARER` remain server-only; the bearer token is not a
`NEXT_PUBLIC_*` variable and is not sent to browser JavaScript.

Run the two processes independently:

```sh
# backend
cd koko-app
zig build generate
zig build run

# frontend
cd ../frontend
npm install
npm run dev
```

The frontend Dockerfile produces a standalone Next.js image on port 3000. The
backend remains deployable as its separate Zig image on port 8080.
