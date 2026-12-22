# KokoW adapter

`server.zig` is the native benchmark application. It exercises the public KokoW
facade and canonical response/template contracts without changing production
runtime code. It is the reference implementation for
[`../workload-contract.json`](../workload-contract.json):

`/health`, `/plaintext`, `/empty`, `/headers`, `/json`, `/echo`,
`/route/:id`, `/wild/*path`, `/query`, `/render`, `/render/dynamic`,
`/render/size/:bytes`, `/static`, `/stream`, and `/stream/dynamic`.

The runner validates complete response bodies for every successful observation.
The fixture disables the runtime's conservative per-connection request cap so
keep-alive measurements measure connection reuse rather than an adapter-forced
close.
