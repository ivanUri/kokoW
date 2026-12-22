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
```

The direct API is:

```text
node benchmarks/performance/harness/runner.ts --profile quick --framework kokow
```

Useful options are `--framework`, `--workload`, `--profile`, `--concurrency`,
`--payload` (bytes), `--duration` and `--warmup` (milliseconds), `--repeats`,
`--optimize`, `--baseline`, and `--output`. `--baseline` must point to a verified prior run;
the runner never invents or silently promotes a baseline.

The current repository contains one executable adapter: `kokow`. The requested
third-party adapters are represented by an explicit support matrix in
`adapters/README.md`; they remain `NOT_SUPPORTED` until a pinned, official,
buildable configuration is added. No cross-framework number is reported for an
unsupported adapter.

Results are immutable run directories under `results/` and are ignored by Git.
Each run contains the exact configuration, environment fingerprint, raw
observations, validation, summary, CSV and generated Markdown report. A result
is only comparable when the environment and workload contract match.

## Status vocabulary

`PASS`, `FAIL`, `BUILD_FAILED`, `NOT_SUPPORTED`, `NOT_MEASURED`, `SKIPPED`,
`BLOCKED`, and `INCONCLUSIVE` are deliberately distinct. In particular,
missing baseline data is `INCONCLUSIVE`, not a passing regression gate.

## Scope

The first native adapter covers real loopback HTTP requests for plaintext,
JSON, empty/header responses, POST body parsing (including chunked requests),
keep-alive versus connection churn, 404 handling, parameter/query/wildcard
route matching, compile-time and sized buffered template rendering, and
streamed template rendering. The harness validates complete response bodies,
status, media type and declared headers. It records startup-to-first-valid-
response, process RSS and CPU samples when the host exposes them. It does not
claim allocation counts, hardware counters, or endurance completion when those
instruments were not available or the configured duration was not actually
run.
