# Benchmarks

Performance claims must be backed by reproducible benchmarks here. The native
KokoW API benchmark measures both transport hot paths and dependency-sensitive
database work as separate workloads.

The SEO subsystem has a native allocator-backed probe. It measures head,
sitemap, and RSS rendering together:

```sh
zig build seo-bench -Doptimize=ReleaseFast
```

The output is a local measurement of rendering cost, not an HTTP throughput
claim; compare only runs with the same host and build mode.
Run the repeatable loopback benchmark after building the native demo:

```sh
zig build
node benchmarks/http.ts --iterations 1000 --concurrency 16 --warmup 100
```

The PostgreSQL-backed API has a native hot-path benchmark:

```sh
zig build -Doptimize=ReleaseFast
node benchmarks/koko-api.ts --iterations 1000 --concurrency 32 --warmup 200
```

It measures static plaintext, JSON serialization, bounded CPU work and bulk
JSON responses. The API also exposes `/bench/database` for a separate manual
PostgreSQL round-trip check; database latency is dependency/host-sensitive and
should not be mixed into the CPU/HTTP hot-path baseline.

The command prints JSON containing the exact workload, platform, toolchain,
throughput and latency percentiles. It is a measurement harness, not a fixed
performance promise; compare results only with the same build mode and host.

## High-level versus low-level API

```sh
zig build facade-bench -Doptimize=ReleaseFast
node benchmarks/facade.ts --iterations 250 --concurrency 16 --warmup 32 --repeats 4
```

Both modes use the same handlers, body budget, workers and loopback
workload. Runs alternate mode order and report throughput, p50/p95/p99,
working-set/RSS, timeouts and errors per run. The functional gate requires
all measured responses to succeed and the oversized request to return 413.
Use `--output path.json` to save the raw report to a new file. CI captures
its own report as an artifact. Set throughput budgets using representative
workload and a controlled target host.
