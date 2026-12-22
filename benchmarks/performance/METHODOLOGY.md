# Performance Lab methodology

## Measurement contract

Each observation is a closed-loop request: a worker starts a timer, sends one
request, reads the complete response body, validates status/content/type and
only then counts the request as completed. Transport errors, timeouts and
validation failures are retained separately. Throughput is therefore
`valid_completed_requests / measurement_seconds`, never requests merely handed
to a client socket.

The runner starts a freshly built native binary for each scenario, waits for the
child to survive its startup gate, then uses the first workload warm-up request
as the protocol-level readiness check. That request must return the expected
complete body before measurement begins. The recorded startup metric is the
elapsed time from process spawn through that first valid response; it is not a
claim about linker or runtime initialization alone. This avoids opening a
disposable readiness socket on the Windows threaded transport, where a second
connection would itself change the behavior being measured. The runner then
measures for the configured duration, samples process resources, and kills the
complete process tree in a `finally` path. A run directory is created with
exclusive file creation and is never overwritten.

`quick` is a correctness/regression smoke. `standard` uses a 10-second warm-up,
30-second measurement and five repetitions for its HTTP workloads. The CLI
override units are milliseconds (`--duration 30000 --warmup 10000`). `stress`
increases closed-loop concurrency subject to the host safety limits.
`endurance` is configured for 10, 30 and 60 minute profiles but is never
described as complete until its elapsed wall time is recorded in the run.

## Comparability

The manifest records OS, kernel/release, CPU, architecture, cores, RAM, Zig and
Node versions, framework SHA and dirty state, dependency lock hash, binary
SHA-256, optimize mode, worker budget, topology, and the complete workload
configuration. Unknown fields are `NOT_MEASURED`. Credentials and arbitrary
environment variables are never copied into a fingerprint.

Baseline comparison requires the same framework, workload ID, optimize mode,
payload, concurrency, profile contract and compatible environment. Thresholds
are configurable and default to throughput -5%, p95 +5%, p99 +10%, RSS +5% and
any newly observed errors. A missing, mismatched or statistically insufficient
baseline produces `INCONCLUSIVE`.

## What is measured and what is not

HTTP latency, valid throughput, status/body/content-type/header correctness,
transport/validation errors, startup-to-first-valid-response, and sampled
process RSS/CPU are measured where the host API provides them. CPU is process
CPU time expressed as a percentage where 100% is one logical core. Allocation
count, allocator-reserved bytes, CPU cycles, cache misses, syscalls, lock
contention and stack usage require an explicit instrument and are reported as
`NOT_MEASURED` by the normal runner. They must not be inferred from RSS or
request counts.

The HTTP adapter is intentionally an application-shaped benchmark server, not
a copy of the framework runtime. Rendering comparisons use equivalent output
and preserve the template engine's escaping contract. A third-party adapter is
not ranked until it has an equivalent request/response contract and a pinned
build.
