# Workload catalog

The executable catalog is `catalog.ts`; category directories are documentation
boundaries rather than duplicated implementations. HTTP, JSON, routing,
rendering and streaming scenarios are currently executable by the KokoW
adapter. Concurrency is a profile dimension, memory is sampled by the process
monitor, and startup/endurance are runner lifecycle dimensions. A missing
instrument remains `NOT_MEASURED`.

| Category | Executable evidence |
|---|---|
| HTTP/JSON | `catalog.ts` and KokoW routes |
| Routing | parameter and wildcard route observations |
| Rendering | buffered template and static-page routes |
| Streaming | streamed template route |
| Concurrency | profile concurrency values and achieved worker count |
| Memory | `raw/resource-samples.csv` RSS samples |
| Startup/endurance | profile lifecycle and elapsed wall time |
