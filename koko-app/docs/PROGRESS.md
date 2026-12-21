# KokoWatch progress

## Implemented in the foundation batch

- KokoB is pinned and linked into `koko-app`.
- KokoB is now the only runtime storage dependency for both KokoWatch and the
  reference items CRUD; the app no longer links libpq or owns SQL migrations.
- KokoB lifecycle, namespace, revision write, head/history and object listing
  are wrapped by the application storage client.
- Domain model boundaries exist for shops, products, variants, prices and
  snapshots.
- Shopee URL normalization extracts public identifiers and rejects unsupported
  hosts.
- Shop register/list routes are generated from Koko IDL and persisted in KokoB.
- Docker and Compose persist the KokoB directory with a non-root runtime user.
- Mock load tooling generates 100 shops, 100 products and 9,000 dated price
  observations; bounded loading and paginated history are verified.

## Verification

The following was run on Windows x64 with Zig 0.17.1:

| Command | Result |
|---|---|
| `zig fmt` | PASS |
| `zig build generate` in `koko-app` | PASS |
| `zig build test --summary all` in `koko-app` | PASS: 13/13 |
| `zig build test -Doptimize=ReleaseSafe --summary all` in `koko-app` | PASS: 13/13 |
| `zig build -Doptimize=ReleaseSafe` in `koko-app` | PASS |
| `node koko-app/sdk-smoke.ts` | PASS: generated SDK CRUD, pagination, auth, validation, HEAD/204, restart and KokoB audit inspection |
| `node scripts/load-mock.mjs --concurrency 8` | PASS: 9,200 requests in 79.82s, 115.3 req/s on Windows x64 |
| Reload/list/history after mock load | PASS: 100 shops, 100 products, 90 price records |

## Explicitly blocked or remaining

- Live Shopee collection is BLOCKED until permission and a compliant source
  integration are supplied. The adapter returns an explicit error.
- Variant/snapshot APIs, discovery pagination, scheduler/jobs, alerts,
  dashboard and metrics are not complete. Generated product/price client
  coverage still needs an application smoke script.
- Docker execution was not verified locally because Docker is unavailable in
  this environment.
- Linux/macOS native runs, production backup/restore and target SLA benchmarks
  remain unverified.
