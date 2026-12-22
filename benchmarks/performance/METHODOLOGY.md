# Performance Lab methodology

## Measurement contract

Workload contract version 4 runs request-derived variants for parameters,
wildcards, query values, dynamic models and request bodies. Dynamic HTML,
pre-rendered HTML, synthetic sized buffers and native template streaming are
separate categories; an adapter declares unsupported categories instead of
receiving a fabricated score.

Each observation is a request under an explicit load model. Closed-loop
workers send the next request only after the prior request has completed;
open-loop mode schedules an offered rate while bounding active in-flight work.
The runner records attempted, completed (a complete HTTP reply), successful
(reply passed the contract), HTTP, transport, timeout and validation counts
separately. Throughput is `successful / measurement_seconds`, never requests
merely handed to a client socket. Measurement stop is followed by a bounded
drain; the scenario safety deadline remains the only absolute deadline that
can cancel an in-flight request at the boundary. Open-loop accounting keeps
scheduled arrivals, actual arrivals, dispatched requests and dropped arrivals
separate; queue waiting and scheduling delay are recorded and pending work is
bounded.

The runner starts a freshly built native binary for each scenario from the
adapter execution manifest, records
spawn-to-listen using one TCP listener probe, then uses the first workload
warm-up request as the protocol-level readiness check. That request must return
the expected complete body before measurement begins. The first-valid-response
metric includes process spawn and listener startup; it is not a claim about
linker or runtime initialization alone. Warm-up and monitoring are outside the
measurement interval. A separate child monitor samples RSS/CPU with wall-clock
timestamps and a monotonic clock; its stop overhead is recorded. The runner
measures for the configured duration, drains, samples the final resource state,
and kills the complete process tree in a `finally` path. A run directory is
created with exclusive file creation and is never overwritten.

`quick` is a correctness/regression smoke with a 2-second warm-up. `standard`
uses a 10-second warm-up, 30-second measurement and five repetitions for its
HTTP workloads. The CLI override units are milliseconds
(`--duration 30000 --warmup 10000`). `stress` increases closed-loop concurrency
subject to the host safety limits; `--mode open --rate N` exercises offered-rate
load instead. Every profile has a scenario cap, response-size cap, socket
limit, RSS limit and cleanup path.

## Comparability

The manifest records OS/release, CPU model and core counts, RAM, Zig and Node
versions, framework SHA and dirty state, dependency lock hash, binary SHA-256,
optimize mode, worker budget, topology and the complete effective workload
configuration. Unknown fields are `NOT_MEASURED`. Credentials and arbitrary
environment variables are never copied into a fingerprint.

Baseline comparison requires the same framework, OS/release/architecture, CPU
model and core counts, Node/Zig toolchain, dependency lock hash, optimize mode,
worker topology, workload contract version, effective configuration, and the
same symmetric workload/concurrency/payload set. Candidate and baseline code
SHA/binary hash are intentionally allowed to differ. Per-workload rows report
median, median absolute deviation (MAD), coefficient of variation (CV), p95,
p99 and error-rate deltas. Thresholds default to throughput -5%, p95 +5%, p99
+10%, RSS +5% and any newly observed error rate. Missing/null evidence,
asymmetry or incompatible contracts are `INVALID`/`INCONCLUSIVE`, never a
silent pass. A repetition group is marked noisy when CV exceeds 15% or
MAD/median exceeds 10%; the raw values remain in the comparison artifact.

## What is measured and what is not

HTTP latency, valid throughput, status/body/content-type/header correctness,
content length when declared, JSON semantics, checksum correctness,
transport/validation errors, startup-to-first-valid-response, in-flight
concurrency and sampled process RSS/CPU are measured where the host API
provides them. CPU is process CPU time expressed as a percentage where 100%
represents one logical core. Allocation count, allocator-reserved bytes, CPU
cycles, cache misses, syscalls, lock contention and stack usage require an
explicit instrument and are reported as `NOT_MEASURED` by the normal runner.
They must not be inferred from RSS or request counts.

The HTTP adapter is intentionally an application-shaped benchmark server, not
a copy of the framework runtime. Its keep-alive fixture disables the runtime's
conservative per-connection request cap so reuse is measurable; the explicit
connection-churn workload still sends `Connection: close`. Rendering
comparisons use dynamic data, loops, conditionals, Unicode and equivalent
escaping. A third-party adapter is not ranked until it has an equivalent
request/response contract, a pinned upstream commit and dependency lock, a
successful build on the target platform, valid checksums and a repeatable
harness run. Adapter manifests under `adapters/*/adapter.json` record those
facts and preserve exact blockers when a framework cannot be built or run on
the current host. Cross-framework comparison is a separate command and rejects
asymmetric matrices or incompatible host/toolchain/configuration evidence.
