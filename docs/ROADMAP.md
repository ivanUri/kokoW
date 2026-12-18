# Delivery roadmap

Each phase is measured by tests and evidence, not source-file presence.

## P0 — reliable native foundation

- Initial dispatch, HTTP adapter, generated-contract smoke slice (this base).
- Deadline/cancellation ownership, concurrent bounded connections and backpressure.
- Streaming request/response bodies, strict chunked framing and keep-alive.
- Route groups, deterministic route index, request limits and hostile input tests.
- Cross-platform and load regression, allocator-failure tests, fuzzing.
- Record real throughput/p50/p99 and memory, compare with a minimal Zig HTTP
  baseline under identical workload and toolchain.
- Exit: native integration and failure-path gates green, documented limits and
  measured budgets; no public-production claim earlier.

## P1 — contract-first framework

- Versioned HTTP mapping metadata separate from WebIDL.
- Generate typed endpoint adapters from pinned Koko IDL canonical evidence.
- Required/default/optional validation and consistent structured error responses.
- [x] Deterministic OpenAPI and TypeScript SDK generation; contract drift CI.
- Routing groups, middleware policies, application service registration.
- Integrate Koko WebSocket via transport contract, test event lifetimes.
- Exit: real application calls generated endpoints and generated clients;
  missing capabilities fail explicitly. No hand-written generated files.

## P2 — broader application platform

- Sessions, concrete authentication adapters, authorization policies and
  distributed rate-limit coordination.
- Static assets, multipart, streaming/SSR hooks, metrics, signal wiring and hard
  graceful-shutdown deadline.
- Vendor-neutral storage engine contracts; optional KokoB and external database
  drivers remain application integrations.
- Coingloo local integration as a real application, with a documented benchmark.
- Stable package/CLI docs, release and compatibility policy.
- Exit: supported features tested across the published target matrix;
  security and performance reviews before production release.

HTTP/2, HTTP/3, distributed jobs and other features are separate scope decisions.
Do not add them just to increase feature counts.
