# ADR-0062: Isolate and complete Performance Lab measurement integrity

## Status

Accepted

## Context

The Performance Lab could validate response bodies and sample resources, but
the monitor used synchronous platform subprocesses in the runner event loop.
The request loop also conflated attempted, completed and successful work,
ended requests at the measurement boundary, and compared baselines by partial
environment fields and raw error counts. Startup, connection reuse, effective
configuration, artifact integrity and dynamic rendering were not sufficiently
visible to audit a result.

## Decision

Keep the benchmark boundary as a leaf and make the evidence contract explicit:

- resource sampling runs in a child monitor worker with wall-clock and
  monotonic timestamps; monitor stop overhead and monitoring on/off are
  recorded;
- each request has one absolute deadline, while the measurement interval has a
  separate bounded drain and scenario safety deadline;
- closed-loop and open-loop modes record attempted, completed, successful,
  HTTP, transport, timeout and validation outcomes, achieved/in-flight
  concurrency, socket creation/reuse and configured limits;
- startup is split into spawn, TCP listen and first valid workload response;
- validation includes status, body, declared content length, media type, headers,
  JSON semantics, exact bytes and SHA-256 where declared;
- effective configuration, environment/toolchain, commands and SHA-256 artifact
  manifests are written without overwriting an existing run directory;
- baseline comparison requires a full compatible contract and symmetric
  workload keys, reports median/MAD/CV and error-rate deltas, and uses the
  statuses `PASS`, `REGRESSION`, `INVALID`, `INCONCLUSIVE`, `NOT_SUPPORTED`
  and `NOT_RUN`;
- the native KokoW adapter is allowed to disable its conservative per-connection
  request cap so keep-alive reuse is measurable; the connection-churn workload
  remains the explicit close-per-request contrast.

## Alternatives

- Keep platform sampling in the runner: rejected because synchronous
  `execFileSync` can distort event-loop scheduling and throughput.
- Count every sent request as completed: rejected because transport, timeout
  and invalid-response work would inflate throughput.
- Compare only matching rows and ignore missing workloads: rejected because a
  changed workload set can make an incomplete run look better.
- Use raw error totals: rejected because totals are not comparable when the
  attempted request counts differ; error rate is the comparable quantity.
- Treat missing metadata as zero or null: rejected because absent evidence must
  be visible as `INVALID` or `INCONCLUSIVE`.

## Consequences

Reports are more verbose and some old baselines become `INVALID` or
`INCONCLUSIVE` until regenerated under the new contract. Monitor overhead and
load-generator saturation are visible, not silently folded into server
throughput. The adapter remains a fixture and does not add benchmark code to
runtime or HTTP primitives. Allocation counters, hardware counters and
unsupported third-party adapters remain explicit `NOT_MEASURED`/
`NOT_SUPPORTED` limits.

## Migration / rollback

Existing result directories remain immutable and readable as historical
artifacts. New runs use a new workload contract version and write a new
directory; no baseline is overwritten. Rollback can remove the new runner
fields and adapter fixture option, but the ADR and recorded reports must remain
as historical evidence.
