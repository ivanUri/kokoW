# KokoW Performance Lab finalization

Date: 2026-12-22  
Platform: Windows x64, Zig 0.17.1, Node v22.23.5  
Implementation checkpoint: `d73dc02`  
Verified baseline: `benchmarks/performance/baselines/verified/2026-12-22T12-43-29-091Z_kokow_win32_3ca1c340`

## Completed contract

- Resource monitoring is isolated in `monitor-worker.ts`; synchronous OS
  sampling cannot block the load-generator event loop.
- Request accounting distinguishes attempted, complete replies, successful
  validations, HTTP errors, transport errors, timeouts and validation errors.
- Closed-loop and open-loop modes record achieved/max/average in-flight
  concurrency, offered rate, socket creation/reuse and configured socket limit.
- Each request has one absolute deadline. Measurement stop uses a bounded drain;
  scenario safety remains the cancellation boundary.
- Startup records spawn, TCP listen and first valid workload response separately.
- Validation covers status, complete body, declared content length, media type,
  required headers, JSON semantics, Unicode/escaping and SHA-256 where declared.
- Artifacts include effective config, environment/toolchain, commands,
  validation, raw HTTP/resource data, report, comparison and checksums. Existing
  output directories are never overwritten.
- Regression comparison requires full environment/toolchain/configuration
  compatibility and symmetric workload keys. It reports median, MAD, CV and
  error-rate deltas with `PASS`, `REGRESSION`, `INVALID`, `INCONCLUSIVE`,
  `NOT_SUPPORTED` and `NOT_RUN` semantics.
- The native fixture contains dynamic render/stream workloads with loops,
  conditionals, escaping and Unicode. Keep-alive and connection-churn are
  separate workload policies. Every requested framework now has a pinned
  `adapter.json`; http.zig and Tokamak have source/build packs, while zzz,
  Zinc, Jetzig and Zap retain explicit platform/toolchain blockers.

## Evidence

| Check | Result |
|---|---|
| `node scripts/architecture.ts` | PASS: 0 errors, 0 warnings |
| Performance Lab TypeScript tests | PASS: 12/12 |
| `zig build perf-test` | PASS |
| `zig build perf-app -Doptimize=ReleaseFast` | PASS |
| `zig build perf-quick` | PASS: 16 observations, zero errors |
| Verified baseline | PASS: 16 workloads × 5 repetitions, 80 observations, clean tree, zero failures |
| Monitor A/B | PASS: on produced samples; off produced zero samples |
| Open-loop smoke | PASS: 500 offered req/s, 499 attempted, 494.18 successful req/s |
| Standard scope | `FAIL` retained: churn sustained closed-loop produced 34 timeouts; chunked echo produced 1 |
| Stress smoke | `FAIL` retained: concurrency 50 produced 42 deadline timeouts |
| Endurance smoke | concurrency 10 produced 2 timeouts; concurrency-1 control PASS |
| Low-rate churn control | PASS at 100 req/s open-loop |

The failed scenarios are evidence, not promoted performance numbers. They show
that this Windows adapter/host cannot sustain the tested closed-loop churn and
concurrency-50 stress without request deadlines. The harness keeps those errors
in raw artifacts and blocks a clean result.

## Deliberate limits

The verified baseline is loopback-only and does not establish a production SLA.
Full official 30-second standard, 10/30/60-minute endurance, Linux/macOS
target runs, allocation counts, hardware counters and repeatable third-party
adapter runs were not completed in this workspace. They remain `NOT_RUN`,
`NOT_MEASURED` or `BLOCKED` in the adapter manifests, rather than being
inferred or fabricated.

The current remaining checklist work is therefore target/deployment policy:
representative target hardware budgets, production security audit, deployment
E2E, upload retention, identity/TLS choices and application-specific WebSocket
reconnect/resubscription policy. Completed Performance Lab implementation items
were removed from the active checklists and retained here as evidence.
