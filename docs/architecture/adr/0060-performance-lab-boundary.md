# ADR-0060: Reproducible Performance Lab boundary

## Status

Accepted

## Context

KokoW had individual loopback and facade benchmarks, but no single contract
for environment fingerprinting, response correctness, process cleanup, raw
evidence, regression comparison or unsupported framework adapters. A benchmark
result could therefore be difficult to reproduce or accidentally confuse a
sent request with a valid completed response.

## Decision

Create `benchmarks/performance` as a leaf tooling boundary. Native benchmark
applications are Zig and use the public KokoW API. TypeScript/Node built-ins
orchestrate builds, readiness, closed-loop HTTP workloads, resource sampling,
immutable run directories, validation, statistics, reports and baseline
comparison. The harness records unknown measurements as `NOT_MEASURED`, keeps
all repetitions, and uses explicit statuses including `NOT_SUPPORTED` and
`INCONCLUSIVE`.

The benchmark boundary may reuse the repository's loopback port allocator, but
it is not imported by runtime, HTTP, routing or middleware. Third-party
adapters require pinned source/configuration and equivalent correctness before
they can produce a number. The normal runner does not infer allocation counts
or hardware counters from RSS.

## Alternatives

- Keep adding independent scripts under `benchmarks`: rejected because process,
  validation and result contracts would diverge.
- Put benchmark helpers in runtime: rejected because performance tooling would
  become a production dependency and distort ownership boundaries.
- Publish numbers copied from external framework benchmarks: rejected because
  environment, workload and correctness would not be comparable.

## Consequences

The repository gains a documented command API and machine-readable evidence,
while raw runs remain ignored and can be uploaded as CI artifacts. A complete
cross-framework ranking and long endurance claim still requires the relevant
adapters/tools to be run on compatible hosts; the lab records that limitation
instead of hiding it.

## Migration / rollback

Existing `benchmarks/http.ts` and `benchmarks/facade.ts` remain compatible.
New work belongs under `benchmarks/performance`. If the lab is retired, remove
its build steps and documentation entry without changing the runtime API; raw
result archives remain independently readable through their manifests.
