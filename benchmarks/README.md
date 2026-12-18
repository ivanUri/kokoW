# Benchmarks

Performance benchmarks are intentionally deferred during architecture
migration. Runtime claims must be backed by reproducible benchmarks here.
Run the repeatable loopback benchmark after building the native demo:

```sh
zig build
node benchmarks/http.ts --iterations 1000 --concurrency 16 --warmup 100
```

The command prints JSON containing the exact workload, platform, toolchain,
throughput and latency percentiles. It is a measurement harness, not a fixed
performance promise; compare results only with the same build mode and host.
