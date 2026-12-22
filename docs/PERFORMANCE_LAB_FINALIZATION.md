# KokoW Performance Lab finalization

Date: 2026-12-22  
Platform: Windows x64, Zig 0.17.1, Node v22.23.5  
Implementation checkpoint: verified working tree on 2026-12-22

## Completed implementation

- The runner uses one manifest-driven build/serve/validate/measure/monitor/
  evidence pipeline for KokoW and third-party adapters. Build commands and
  runtime arguments are structured arrays; `{port}` is explicit, binaries are
  rebuilt, checked for existence and fingerprinted before execution.
- Adapter execution contracts now carry working directory, build command,
  binary, runtime arguments, TCP readiness, worker/queue budget, RSS/shutdown
  limits and process-tree cleanup. http.zig has a full Windows contract run;
  Tokamak remains Linux/macOS-only on this Windows host; zzz and Zinc retain
  explicit blockers; Jetzig and Zap remain blocked/unsupported.
- Workload contract v4 uses request-derived variants for route parameters,
  wildcards, query values, dynamic models and request bodies. Echo validates
  body size plus SHA-256. Streaming validates chunked transfer, chunk count and
  first-byte evidence. Buffered sized rendering is labelled synthetic.
- The runtime worker pool now requeues eligible keep-alive connections after a
  request. An idle connection no longer pins a worker while queued connections
  wait; task ownership and final release are covered by a native regression
  test. Template streaming flushes bounded chunks and has an integration test.
- Open-loop accounting records scheduled/actual/dispatched/dropped arrivals,
  scheduling delay and queue waiting. Connection counters reset at every
  measurement concurrency and separate warm-up reuse. Request outcomes satisfy
  `attempted = successful + failed + cancelled + pending`.
- RSS limits can stop the process through the monitor worker; monitor status,
  malformed output, limit events, cleanup timeout and port release are stored
  in each observation. Evidence validation checks the scenario matrix,
  counters, binary hash, artifacts and SHA-256 checksums.
- Cross-framework comparison is a separate command and requires matching host,
  toolchain, load generator, configuration, workload matrix, three repetitions
  and measured RSS. The native microbenchmark lane reports ns/op and ops/s
  while leaving allocation/hardware counters `NOT_MEASURED`.

## Current evidence

| Check | Result |
|---|---|
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |
| `zig build test --summary all` | PASS: 171/173 native tests, 2 skipped; Windows socket disconnect diagnostics remain on stderr of the existing close/cancel tests |
| `zig build perf-test` | PASS: 16/16 TypeScript performance tests |
| `zig build perf-micro` | PASS: 100,000 iterations; 2,600.844 ns/op and 384,490.573 ops/s; allocation counters remain `NOT_MEASURED` |
| `zig build perf-quick` | PASS: `benchmarks/performance/results/2026-12-22T16-21-10-514Z_kokow_win32_c4bb8253`; 21 observations, 104,976 attempted and 104,976 successful requests, zero failures, evidence/checksums valid |
| Post-fix stress smoke | PASS: `benchmarks/performance/results/stress-post-fix-f7c9d141-4c0a-4533-95ec-0ada80f0f61c`; concurrency 50, plaintext/echo/template streaming, 3 observations and zero failures |
| Standard representative | PASS: `benchmarks/performance/results/standard-representative-b163f2b2-bab0-48c2-954b-6fd847e63a74`; keep-alive, 30 s x 3, 452,447 attempted and successful, throughput 4,932-5,190 req/s, peak RSS 3,366,912 bytes |
| http.zig adapter | PASS: `benchmarks/performance/results/httpz-contract-post-6e8a1b7c-f113-4d7c-9d6b-4e01d9433ac7`; 21/21 v4 observations, zero failures, evidence/checksums valid |
| Cross-framework comparison | PASS: `benchmarks/performance/results/cross-on-comparison-31cfa6fa-4c7e-45d2-8215-517b34a2a3ae.json`; KokoW and http.zig, same host/config, 3 repetitions, monitoring on, RSS present |
| Keep-alive regression | PASS: concurrency 100, 8,437/8,437 successful, zero timeouts; 99 new sockets and 8,338 reused |
| Chunked echo regression | PASS: concurrency 50, 6,141/6,141 successful, zero timeouts |
| Connection churn diagnostic | FAIL retained as evidence: `benchmarks/performance/results/churn-post-fix-11e6346c-5921-457a-9dec-c4d86c15910d`; 2,635 attempted, 2,611 successful, 24 `connect ETIMEDOUT`, zero transport errors after connect |

## Timeout conclusion

The earlier keep-alive/stress timeout pattern was caused by the runtime's
connection-per-worker loop: a worker could remain blocked on an idle persistent
connection, starving queued connections. The requeue fix removes that pattern;
the post-fix concurrency-100 and stress evidence above pass without increasing
request deadlines.

Connection churn is a separate Windows loopback/client-connection limit. Its
failures are `connect ETIMEDOUT` while opening thousands of `Connection: close`
sockets, with no server response validation or handler timeout involved. The
harness retains those failures, reports socket activity and does not promote
the churn run as a clean performance result. Increasing the listener backlog
from the Zig default 128 to 1024 did not materially change one rerun (24 versus
23 connect timeouts), so that speculative change was not retained.

## Deliberate limits

The successful numbers are loopback evidence on one Windows host, not a
production SLA. The full Cartesian 30-second standard matrix, 10/30/60-minute
endurance lanes, native Linux/macOS executions, allocation instrumentation and
independent external load-generator cross-check remain `NOT_RUN` or
`NOT_MEASURED`. No old baseline was rewritten; old v3 artifacts remain
historical and are not comparable to contract v4.

Reproduce the main checks with:

```text
node scripts/architecture.ts
zig build test --summary all
zig build perf-test
zig build perf-micro
zig build perf-quick
node --experimental-strip-types benchmarks/performance/harness/runner.ts --framework httpz --profile quick --workload http.plaintext --duration 150 --warmup 100 --repeats 1 --concurrency 1 --monitoring off --max-load-cpu 500
```
