# KokoW performance evidence index — 2026-12-23

This index records the benchmark rerun after the repository update. The
measurement artifacts remain in the ignored `benchmarks/performance/results/`
directory; the phase reports below are tracked and pushed so the evidence is
available even when raw results are not committed.

The post-core-stabilization quick verification is recorded below as a separate
run on commit `9daf8dd`; it does not overwrite the earlier full standard matrix
or its retained failures.

## Source and host

- Current repository HEAD after the evidence metadata fix: `4747ec3`
- Runtime/application source measured by the phase runs: `cb16e22`
- Platform: Windows x64, Windows 10.0.19045
- CPU: AMD Ryzen 9 5900X, 24 logical cores
- Toolchain: Zig 0.17.1, Node v22.23.5
- Load generator: Node built-in HTTP client over `127.0.0.1`
- Worktree was clean for every completed run.

The later commits `76445de`, `abd74c8` and `a523134` only add the phase
evidence reports. Commit `4747ec3` fixes comparator identity reporting and adds
its test; it does not change the native benchmark server.

## Standard profile — split into complete phases

The standard profile is 30 seconds measurement, 10 seconds warm-up, five
repetitions, concurrency 1 and monitoring on. Splitting does not reduce the
matrix: the three phases together contain all 110 standard observations and
all standard workload variants.

| Phase | Observations | Attempted | Successful | Failed | Status | Report |
|---|---:|---:|---:|---:|---|---|
| HTTP core | 35/35 | 7,138,683 | 7,138,683 | 0 | PASS | [standard core](PERFORMANCE_STANDARD_CORE_2026-12-23.md) |
| Routing/rendering | 60/60 | 10,958,168 | 10,958,163 | 5 | FAIL retained | [routing/rendering](PERFORMANCE_STANDARD_ROUTING_RENDER_2026-12-23.md) |
| Streaming | 15/15 | 3,163,879 | 3,163,879 | 0 | PASS | [streaming](PERFORMANCE_STANDARD_STREAMING_2026-12-23.md) |
| **Total** | **110/110** | **21,260,730** | **21,260,725** | **5** | **FAIL retained** | — |

The five standard failures are isolated to the default parameter-routing
workload. They are recorded as request deadlines/connect timeout evidence and
were not removed from the total.

## Other completed runs

| Run | Result | Raw artifact |
|---|---|---|
| Quick correctness, full workload contract | 21/21; 144,318 attempted and successful; 0 failures; checksum PASS | `benchmarks/performance/results/2026-12-22T20-25-09-202Z_kokow_win32_d22b88b6` |
| Endurance, official profile | 6/6; 36,084,875 attempted; 36,084,873 successful; 2 timeout failures; checksum PASS | `benchmarks/performance/results/2026-12-22T19-08-54-339Z_kokow_win32_127a991c` |
| Stress matrix smoke | 204/210; 1,553,926 attempted; 1,438,455 successful; 115,472 failures; checksum PASS | `benchmarks/performance/results/2026-12-22T20-10-19-644Z_kokow_win32_f9f83091` |
| Cross-framework | PASS; KokoW/http.zig, 3 repetitions, same host/config, RSS and p50/p95/p99 present | `benchmarks/performance/results/cross-final-2026-12-23.json` |

Cross-framework medians for `http.plaintext`, concurrency 1 and 128-byte
payload were: KokoW 6,829.794 req/s, p50 0.1381 ms, p95 0.1610 ms, p99
0.2202 ms, peak RSS 5,607,424 bytes; http.zig 6,977.984 req/s, p50 0.1268
ms, p95 0.1610 ms, p99 0.2202 ms, peak RSS 5,013,504 bytes. Both had zero
error rate. This is one verified descriptive row, not a general framework
ranking.

The endurance failures occurred only in `streaming.template` at concurrency
50. The stress matrix used all 7 concurrency levels, all 5 payload sizes and
all workload variants, but intentionally used 1,000 ms measurement and one
repeat per scenario. It is a matrix-coverage smoke, not the official
30,000 ms × 3 stress profile.

## Validation and limitations

- Architecture governance: PASS, 0 errors and 0 warnings.
- Performance TypeScript tests: 17/17 PASS.
- Native Zig test build: PASS, 9/9 build steps; the existing Windows socket
  close/cancel diagnostics are not part of the performance phase result.
- Native microbenchmark: 100,000 iterations, 2,679.659 ns/op and 373,181.812
  ops/s; allocation and hardware counters remain `NOT_MEASURED`.
- Completed phase artifacts have SHA-256 checksums; the stress smoke explicitly
  records its 204/210 observation shortfall rather than hiding it.
- The canceled monolithic standard rerun created only metadata and is not used
  as evidence; it was replaced by the three complete standard phases above.
- The original pre-split standard run on `56a5e63` is historical and is not
  mixed into the current index because the repository advanced to `cb16e22`
  during the task.
- Allocation counts, hardware counters, Linux/macOS native execution and the
  literal full stress profile remain `NOT_MEASURED`/`NOT_RUN`.

## Post-core-stabilization quick verification

The quick profile was rerun after the handler-slot and terminal-timeout fixes
were pushed. It covered the complete 21-workload quick contract and produced a
verified evidence bundle. The workload result is PASS; baseline comparison is
INCONCLUSIVE because this invocation was not supplied a verified regression
baseline.

| Field | Result |
|---|---|
| Commit | `9daf8dd50f3d96a4c0a7d2011842ac291d2c73fb` |
| Run directory | `benchmarks/performance/results/2026-12-23T05-25-10-675Z_kokow_win32_7cac853d` |
| Workloads / observations | 21 / 21 |
| Attempted / successful / failed | 144,489 / 144,489 / 0 |
| Evidence validation | PASS; checksums verified; 0 errors |
| Peak RSS | 5,640,192 bytes |
| Median first-response startup | 114.188 ms |
| Baseline comparison | INCONCLUSIVE: no verified baseline supplied |
| Cleanup | PASS: no `kokow-perf-server` process remained |

## Latest HEAD quick verification

The complete quick contract was rerun after the listener and streaming cleanup
coverage landed at `3e5bc51`. All 21 observations passed their workload
validation and all requests succeeded. The command still returns an overall
`INCONCLUSIVE` status because no verified regression baseline was supplied.

| Field | Result |
|---|---|
| Commit | `3e5bc517a659bf62bea30a1cb0b0cf4c17a95d74` |
| Run directory | `benchmarks/performance/results/2026-12-23T05-40-19-492Z_kokow_win32_a56b9516` |
| Workloads / observations | 21 / 21 |
| Attempted / successful / failed | 142,398 / 142,398 / 0 |
| Evidence validation | PASS; checksums verified; 0 errors |
| Peak RSS | 5,652,480 bytes |
| Median first-response startup | 115.4751 ms |
| Baseline comparison | INCONCLUSIVE: no verified baseline supplied |
| Cleanup | PASS: no `kokow-perf-server` process remained |

The focused connection/thread matrix is documented separately in
[`PERFORMANCE_CONNECTION_THREADS_2026-12-23.md`](PERFORMANCE_CONNECTION_THREADS_2026-12-23.md).
