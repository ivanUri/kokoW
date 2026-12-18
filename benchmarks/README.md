# Benchmarks

Performance claims must be backed by reproducible benchmarks here. The native
KokoW API benchmark measures both transport hot paths and dependency-sensitive
database work as separate workloads.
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
