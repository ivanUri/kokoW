# KokoW Performance Lab

This directory is the reproducible performance and correctness harness for
KokoW. The native workload server is Zig; the runner and report generator are
Node/TypeScript tooling. Nothing in this directory is imported by the runtime
or added to a production application.

## Commands

```text
zig build perf-test
zig build perf-quick
zig build perf-standard
zig build perf-stress
zig build perf-endurance
zig build perf-compare
zig build perf-report
zig build perf-micro
```

The direct API is:

```text
node benchmarks/performance/harness/runner.ts --profile quick --framework kokow
```

Useful options are `--framework`, `--workload`, `--profile`, `--concurrency`,
`--payload` (bytes), `--duration` and `--warmup` (milliseconds), `--repeats`,
`--monitoring on|off`, `--mode closed|open`, `--rate` (requests/second),
`--max-load-cpu` (percent), `--optimize`, `--baseline`, and `--output`.
`--baseline` must point to a verified prior run; the runner never invents or
silently promotes a baseline. `--output` must name a new directory.

The adapter directory contains pinned, machine-readable manifests for KokoW,
http.zig, Tokamak, zzz, Zinc, Jetzig and Zap. Runnable manifests carry a
structured build/runtime contract: working directory, argument arrays, binary,
`{port}` runtime argument, readiness probe, worker budget, resource limits and
cleanup policy. The runner uses that contract for every framework; it has no
KokoW-only measurement branch. zzz and Zinc retain source packs with explicit
platform/toolchain blockers; Jetzig and Zap are recorded as blocked candidates.
The runner reads each manifest and preserves `NOT_RUN`, `BLOCKED` and
`NOT_SUPPORTED` separately. No cross-framework number is reported until each
run has a successful build, complete loopback contract validation, valid
checksums and a repeatable compatible matrix.

Results are immutable run directories under `results/` and are ignored by Git.
Each run contains the exact effective configuration, environment fingerprint,
raw observations, validation, summary, CSV, commands, SHA-256 checksums and
generated Markdown report. Resource monitoring runs in a child worker so
PowerShell/`ps`/`/proc` sampling cannot block the load-generator event loop.
A result is only comparable when the full environment/toolchain/configuration
and symmetric workload contract match.

## Status vocabulary

`PASS`, `REGRESSION`, `INVALID`, `INCONCLUSIVE`, `NOT_SUPPORTED`, `NOT_RUN`,
`FAIL`, `BUILD_FAILED`, `NOT_MEASURED`, `SKIPPED`, and `BLOCKED` are deliberately
distinct. In particular, missing baseline data is `INCONCLUSIVE`, not a
passing regression gate; an incompatible or asymmetric baseline is `INVALID`.

## Scope

The workload contract is version 4. It uses request-derived variants for route
parameters, wildcards, queries, dynamic models and payload bodies. Echo checks
body size plus SHA-256; streaming checks chunked transfer, chunk count and
first-byte evidence.

The first native adapter covers real loopback HTTP requests for plaintext,
JSON, empty/header responses, POST body parsing (including chunked requests),
keep-alive versus connection churn, 404 handling, parameter/query/wildcard
route matching, compile-time and sized buffered template rendering, dynamic
loop/conditional/escaping/Unicode rendering, and streamed template rendering.
The harness validates complete response bodies, status, content length when
declared, media type, declared headers, JSON semantics and SHA-256 checksums.
It records spawn/listen/first-valid-response startup phases, attempted versus
completed versus successful requests, in-flight/achieved concurrency,
connection creation/reuse split by warm-up and each measurement concurrency,
RSS/CPU samples, open-loop and closed-loop mode,
drain and cooldown. It does not claim allocation counts, hardware counters, or
endurance completion when those instruments were not available or the
configured duration was not actually run.

For a verified descriptive comparison after producing compatible run
directories, use:

```text
node --experimental-strip-types benchmarks/performance/harness/cross-framework.ts <kokow-run> <httpz-run> --output comparison.json
```

The native microbenchmarks are an independent hot-path lane. They report
nanoseconds/operation and operations/second only; allocation and hardware
counters remain `NOT_MEASURED` unless a separate instrument is enabled.
