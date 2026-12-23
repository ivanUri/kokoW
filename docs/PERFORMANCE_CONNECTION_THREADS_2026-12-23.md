# KokoW connection/thread capacity evidence — 2026-12-23

## Scope

This report records a focused P1 connection-capacity measurement after the
core stabilization work. It is descriptive evidence, not a regression claim:
the Performance Lab runs had no verified baseline, so their comparison status
is `INCONCLUSIVE`.

| Field | Value |
|---|---|
| Source commit | `3e5bc51` |
| Platform | Windows x64, Windows 10.0.19045 |
| CPU | AMD Ryzen 9 5900X, 24 logical cores |
| Toolchain | Zig 0.17.1, Node v22.23.5 |
| Build | ReleaseSafe `kokow-perf-server` |
| Workload | `http.plaintext`, keep-alive, 128-byte payload |
| Profile | `stress`, 1-second measurement, 2-second warm-up, 1 repeat per scenario |
| Baseline | `INCONCLUSIVE`: no verified baseline supplied |

The normal Performance Lab runner measures RSS, process CPU, queue wait,
latency and protocol outcomes. It intentionally reports thread count, private
bytes and context switches as `NOT_MEASURED`; the first two were sampled here
with a separate Windows process probe. Context switches were not available
from the selected Windows counter provider and are therefore not inferred.

## Native load matrix

Each row is one complete runner invocation containing five observations. The
throughput and latency columns show the minimum–maximum range across those
observations. All four runs used the same workload and safety settings.

| Concurrency | Run status | Throughput req/s | p50 ms | p95 ms | p99 ms | Attempted / successful / failed | Peak RSS |
|---:|---|---:|---:|---:|---:|---:|---:|
| 1 | PASS | 5,510.7426–7,476.6135 | 0.1268–0.1610 | 0.1495–0.2081 | 0.1610–0.2572 | 34,218 / 34,218 / 0 | 5,623,808 B |
| 32 | PASS | 7,967.4363–11,449.9159 | 2.7190–3.7693 | 3.1906–5.6231 | 3.8652–8.0162 | 51,874 / 51,874 / 0 | 7,557,120 B |
| 128 | PASS | 7,773.9060–11,056.0250 | 11.1525–14.4304 | 13.3922–22.4356 | 26.4800–45.1030 | 50,098 / 50,098 / 0 | 13,611,008 B |
| 256 | FAIL | 2,967.4934–10,349.5222 | 22.2035–31.8702 | 27.8818–53.0594 | 62.3888–157.3358 | 45,886 / 45,841 / 45 | 16,740,352 B |

All successful observations reached their requested concurrency and reported
zero queue waiting time. At concurrency 256, four observations had zero
failures; the fifth had 45 failed requests, so the invocation is retained as
`FAIL` rather than averaged into a passing result. The failures are evidence
of a capacity boundary to investigate, not a reason to increase the default
connection-thread budget.

Raw Performance Lab evidence:

- c=1: `benchmarks/performance/results/2026-12-23T05-36-21-954Z_kokow_win32_2cc3e080`
- c=32: `benchmarks/performance/results/2026-12-23T05-33-16-292Z_kokow_win32_c58852bb`
- c=128: `benchmarks/performance/results/2026-12-23T05-32-31-665Z_kokow_win32_e586c3f3`
- c=256: `benchmarks/performance/results/2026-12-23T05-33-43-813Z_kokow_win32_3a651cfc`

Every raw run contains the manifest, effective configuration, checksums and
validation result. The c=128 and c=256 runs were made with the `stress`
profile because the `quick` profile deliberately caps requested concurrency
at 100; the quick-profile c=128 attempt was consequently `BLOCKED` by the
safety guard, not treated as a workload failure.

## Separate Windows process probe

The server was built with ReleaseSafe and sampled while idle, then with 128
silent TCP clients held open. The probe did not issue requests, so these are
connection-footprint observations rather than throughput measurements.

| State | Threads | Working set | Private bytes | CPU time sample |
|---|---:|---:|---:|---:|
| Idle listener | 131 | 5,226,496 B | 37,494,784 B | 0.015625 s |
| 128 silent TCP clients | 131 | 10,031,104 B | 40,660,992 B | 0.015625 s |

The thread count remained 131 between idle and 128 open connections. The
`Win32_PerfFormattedData_PerfProc_Process` context-switch and processor-time
rate fields returned blank/zero samples in this environment, so context
switches are `NOT_MEASURED` here. No conclusion about context-switch cost is
drawn from this probe.

## Decision and follow-up

The current default connection-thread budget remains unchanged. The c=128
scenario is clean and reaches 128 active connections with no queue wait or
request failure. The c=256 scenario is not clean, so changing readiness,
IOCP, or the thread topology would require a separate architecture decision
and a reproduced failure diagnosis. No such runtime architecture change is
made by this evidence-only task.

Native Linux/macOS execution was not available in this workspace; cross-build
evidence does not replace native execution.

## Follow-up isolation of the c=256 failure

The original c=256 matrix intentionally covered five payload sizes. Its one
failed observation was the 1 MiB payload, with `connect ETIMEDOUT` errors while
the server was still entering the high-throughput state; the 128-byte,
1 KiB, 10 KiB and 100 KiB observations had zero failures.

To distinguish connection admission from large-response warm-up, the same
source and runner were executed with one payload size at a time:

| Scenario | Result | Attempted / successful / failed | p50 / p95 / p99 | Raw run |
|---|---|---:|---:|---|
| c=256, 128 B, 2 s warm-up, 3 repeats | PASS | 58,431 / 58,431 / 0 | 22.9066–26.7548 / 27.3127–42.8654 / 51.9942–87.9077 ms | `2026-12-23T09-32-43-351Z_kokow_win32_9fe07326` |
| c=256, 1 MiB, 2 s warm-up, 3 repeats | FAIL: first repeat only | 60,714 / 60,666 / 48 | first repeat p50/p95/p99 22.9066/32.1989/97.2095 ms | `2026-12-23T09-33-20-258Z_kokow_win32_1b617030` |
| c=256, 1 MiB, 10 s warm-up, 1 repeat | PASS | 18,457 / 18,457 / 0 | 24.1261 / 43.7471 / 84.4386 ms | `2026-12-23T09-34-00-868Z_kokow_win32_09269f7b` |

The isolated results support a warm-up/startup capacity boundary for the 1 MiB
response, not a general failure to admit 256 small connections. The default
thread topology remains unchanged. This does not erase the original matrix
FAIL; it explains the observed failure and supplies a reproducible mitigation
for measurement (`10 s` warm-up), not a runtime behavior change.

## Admission backlog regression — 2026-12-23

The baseline was rerun from KokoW `36caf49` with the exact command used for the
earlier isolation (`http.plaintext`, concurrency 256, payload parameter
1048576, 2-second warm-up, 2-second measurement, 3 repeats). It reproduced the
connection-admission failure in repeat 3:

| Source | Status | Attempted / successful / failed | Timeout failures | Raw run |
|---|---|---:|---:|---|
| `36caf49` before fix | FAIL | 58,920 / 58,869 / 51 | 51 `connect ETIMEDOUT` | `2026-12-23T10-00-37-399Z_kokow_win32_b20d3185` |
| `0ab112b` after fix | PASS | 57,450 / 57,450 / 0 | 0 | `2026-12-23T10-03-32-944Z_kokow_win32_5f8ca66b` |

The post-fix repeats reached 256 active connections and created 255 new
measurement sockets each; p50/p95/p99 latency ranges were
23.8773–25.6719 / 29.0545–46.9749 / 55.8169–89.6948 ms. The baseline's
repeat-3 startup rose to 2,723.7025 ms and created 51 replacement connections,
while the post-fix repeats had startup 118.1507–158.4341 ms and no failures.

The confirmed cause was the custom listener's fixed backlog of 128, smaller
than the existing 128 connection threads plus 256 queue entries. The fix
requests `max(128, connection_threads + queue_capacity)` with saturating
arithmetic. It does not increase threads, handler slots, queue capacity or
socket buffers.

The old command's 1 MiB value is a benchmark input payload for `GET /plaintext`,
whose response is 16 bytes; it is not a 1 MiB response test. A separate
post-fix direct probe against `/render/size/1048576` at concurrency 256 ran
three 2-second repeats: 1,504/1,504, 1,689/1,689 and 1,854/1,854 successful
requests, with zero failures and zero response-size validation errors. That
probe is supplementary and is not claimed as a before/after comparison.
