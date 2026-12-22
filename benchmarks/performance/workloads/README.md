# Workload catalog

The executable catalog is `catalog.ts`; category directories are documentation
boundaries rather than duplicated implementations. HTTP, JSON, routing,
rendering and streaming scenarios are currently executable by the KokoW
adapter. Concurrency is a profile dimension, memory is sampled by the process
monitor, and startup/endurance are runner lifecycle dimensions. A missing
instrument remains `NOT_MEASURED`.

| Category | Executable evidence |
|---|---|
| HTTP/JSON | `catalog.ts` and KokoW routes, including headers, 404, churn and chunked request bodies |
| Routing | parameter, query and wildcard route observations |
| Rendering | buffered template, static-page and 1K/100K rendered-body routes |
| Streaming | streamed template route |
| Concurrency | profile concurrency values and achieved worker count |
| Memory | `raw/resource-samples.csv` RSS and CPU samples |
| Startup/endurance | startup-to-first-valid-response lifecycle metric and configured elapsed wall time |
