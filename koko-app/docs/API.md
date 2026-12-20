# KokoWatch API

The first application contract is `contracts/watch.idl` with HTTP details in
`contracts/watch.http.json`. Run `zig build generate` from `koko-app` to update
the generated Zig contract and HTTP adapter.

Current operations:

- `POST /api/v1/shops` registers a normalized Shopee shop URL.
- `GET /api/v1/shops` lists registered shops from KokoB.
- `POST /api/v1/products` registers a public Shopee product under a shop.
- `GET /api/v1/products` lists registered products from KokoB.
- `POST /api/v1/prices` records integer minor-unit listed/current prices.
- `GET /api/v1/products/:product_id/prices` returns the product price history.

Both operations require the configured bearer credential. The route adapter
owns transport validation; the shop service owns URL normalization and stable
identity. Live Shopee collection is intentionally not exposed as a successful
operation until permission and an approved source integration are available.

The existing `/health`, `/ready` and item reference endpoints remain
compatible. `/openapi.json` is generated from the combined health/items and
KokoWatch HTTP mappings and includes the routes above. The generated
TypeScript client is published as `generated/api.ts`.
