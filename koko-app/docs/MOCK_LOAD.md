# KokoWatch mock load

This is an explicit development/load-test fixture. It never runs as part of
production startup and does not represent Shopee data.

Generate 100 shops, one product per shop and 90 daily price observations:

```sh
node scripts/generate-mock.mjs --shops 100 --days 90 \
  --output mock/kokowatch-100-shops-90d.ndjson
```

Load the generated operations into a running development backend with bounded
concurrency:

```sh
KOKOW_APP_BEARER=<64-hex-token> node scripts/load-mock.mjs \
  --input mock/kokowatch-100-shops-90d.ndjson --concurrency 8
```

The default fixture contains 9,200 requests: 100 shop registrations, 100
product registrations and 9,000 price observations. `observed_at` is an ISO
date, and the API stores each observation as a distinct KokoB object. Re-running
the fixture is deterministic at the logical key level and is safe for a local
load test, but it still creates new KokoB revisions.

The price history repository paginates through KokoB objects, so a product's
90-day history is not truncated by the 1,024-object page size.
