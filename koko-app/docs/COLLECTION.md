# Collection boundary

`src/infrastructure/sources/shopee` accepts only HTTPS/HTTP Shopee Vietnam URLs
and extracts public shop, product and model identifiers when present. It
removes query/fragment tracking data and produces a canonical HTTPS URL.

The live collector deliberately returns
`error.LiveShopeeSourcePermissionRequired`. KokoWatch must not bypass CAPTCHA,
robots, login, rate limits or access controls, and must never turn a blocked
source into fake price data. Discovery pagination, checkpointing, bounded
retries and rate limiting belong in the future collector/scheduler boundary.
