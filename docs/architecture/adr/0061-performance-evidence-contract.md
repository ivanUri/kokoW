# ADR-0061: Extend the Performance Lab evidence contract

## Status

Accepted

## Context

The Performance Lab originally validated status and complete response bodies,
but its regression gate did not require response metadata, process CPU, startup
readiness or peak RSS evidence. That left protocol mistakes and memory
regressions outside the evidence used for a performance claim.

## Decision

Keep the benchmark boundary unchanged and extend its machine-readable contract:
workloads may declare an expected media type and headers; the runner records
startup-to-first-valid-response, sampled RSS and process CPU; and compatible
baseline comparison treats missing RSS or insufficient repetitions as
`INCONCLUSIVE` and fails a peak RSS increase above 5%. CPU is reported as
process CPU percentage where 100% represents one logical core. The native
adapter remains an application-shaped benchmark fixture and owns no runner
logic.

## Alternatives

- Continue validating only bodies: rejected because a route can return the
  right bytes with an incorrect protocol representation.
- Infer CPU or allocations from throughput/RSS: rejected because those are
  different measurements and would make the report misleading.
- Treat missing RSS as a pass: rejected because the memory regression gate
  would silently disappear on a host without resource sampling.

## Consequences

The quick and standard profiles exercise more request/response contracts, and
baseline comparison is stricter. Startup is explicitly a protocol-readiness
metric rather than a pure process-initialization metric. Allocation counters,
hardware counters and unsupported adapters remain `NOT_MEASURED` or
`NOT_SUPPORTED`.

## Migration / rollback

Existing result directories remain readable because new fields are optional for
reporting, while old baselines without peak RSS become `INCONCLUSIVE` instead
of silently passing. Rolling back removes the new workload declarations and
comparator fields without changing runtime APIs.
