# KokoW adapter

`server.zig` is a benchmark-only application. It exercises the public KokoW
facade and canonical response/template contracts without changing production
runtime code. Routes are intentionally small and deterministic:

`/health`, `/plaintext`, `/empty`, `/headers`, `/json`, `/echo`,
`/route/:id`, `/wild/*path`, `/render`, `/static`, and `/stream`.

The runner validates complete response bodies for every successful observation.
