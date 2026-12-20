# KokoWatch frontend

This is a separate Next.js application. KokoW remains the native Zig backend;
Next.js is not a dependency of the backend executable.

## Development

Generate the backend client first, then install and run the frontend:

```sh
cd ../koko-app
zig build generate
cd ../frontend
npm install
npm run sync:api
Copy-Item .env.example .env.local
npm run dev
```

Set `KOKOW_API_URL` and the server-only `KOKOW_API_BEARER` in `.env.local`.
Browser code calls the Next.js `/api/kokow` proxy, so the backend bearer token
is never exposed as `NEXT_PUBLIC_*` data. The dashboard reads real shops,
products and price history through `generated/api.ts` and has explicit empty
states instead of fake data.

## Production

```sh
npm run build
PORT=3000 npm run start
```

Deploy the Next.js app and the KokoW executable independently. Configure CORS,
TLS, authentication and the backend URL at the deployment boundary. The
frontend proxy is intended for a same-origin deployment; do not expose the
operator bearer token to untrusted browser JavaScript.
