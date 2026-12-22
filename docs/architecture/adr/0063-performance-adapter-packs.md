# ADR-0063: Pin framework adapter packs and preserve verification state

## Status

Accepted

## Context

The Performance Lab listed several framework names, but most adapter folders
contained only a short `NOT_SUPPORTED` placeholder. That made it impossible to
audit which upstream revision, toolchain, route contract or build command had
actually been considered. It also encouraged treating an unrun adapter as if it
were equivalent to an implemented one.

## Decision

Each framework directory under `benchmarks/performance/adapters` is an adapter
pack with an `adapter.json` manifest. The manifest pins the upstream repository
and commit, toolchain/platform constraints, local source/build artifacts,
commands, workload contract version/routes and evidence state. A shared
`workload-contract.json` mirrors the TypeScript workload catalog.

Runnable packs keep their application source and dependency lock in the pack.
They do not import KokoW runtime modules or modify the request catalog. The
runner reads manifests for non-KokoW requests and preserves `NOT_RUN`, `BLOCKED`
and `NOT_SUPPORTED`; it never creates observations for a pack without a
successful build and full contract run. `IMPLEMENTED_PENDING_VERIFICATION` is
therefore an auditable source state, not a performance result.

The current evidence records http.zig and Tokamak source packs, zzz's
ReleaseFast blocker, Zinc's Windows transport/API blocker, Jetzig's nightly
generated-app requirement and Zap's archived/no-Windows status.

## Alternatives

- Keep one README status table: rejected because it cannot carry a dependency
  lock, route parity or machine-readable evidence.
- Vendor complete third-party repositories: rejected because it increases the
  core repository surface and turns optional integrations into maintenance
  dependencies.
- Generate placeholder benchmark rows for every framework: rejected because it
  would fabricate comparative evidence.
- Put third-party adapters in `src/`: rejected because adapters are benchmark
  leaf applications and do not belong to runtime or protocol primitives.

## Consequences

Adapter folders are useful and reproducible even when a host cannot run a
framework. Build/run instructions and blockers are visible in both humans and
automation. Cross-framework ranking remains conservative: source presence or a
cross-target compile is not promoted until the exact target platform completes
the full loopback contract and Performance Lab run.

## Migration / rollback

The previous support table remains represented by the manifests, with no
historical metric rewritten. A future verification job can update only the
manifest evidence and add immutable result artifacts. Rollback may stop
selecting a pack, but must retain the pinned manifest and blocker evidence.
