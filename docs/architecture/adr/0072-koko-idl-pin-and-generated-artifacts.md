# ADR-0072: Pin Koko-IDL and commit deterministic generated contracts

## Context

KokoW's CI run `51259184011` ran `zig build generate` in `koko-app` and then
failed its generated-artifact drift check. The pinned Koko-IDL generator emits
the compiler-owned `__koko_idl_BigInt` helper in native contract output, while
the committed `health.contract.zig` and `watch.contract.zig` files predated
that output. The application compiled successfully; the failure was a stale
generated artifact, not a reason to weaken the CI diff assertion.

The Koko-IDL repository has since advanced to the verified remote main commit
`7c399db14b21a8d2453f98cf5666854e29107370`, which includes the current
compiler scalability/resource-limit fixes. KokoW must consume Koko-IDL as an
external compiler dependency and must not duplicate its semantics.

## Decision

Pin Koko-IDL to `7c399db14b21a8d2453f98cf5666854e29107370` and its exact Zig
package hash in every KokoW consumer lockfile: the root, `koko-app`, the
PostgreSQL example and all three CLI project templates. Regenerate committed
`koko-app` contract artifacts with `--utf8-strings` using that pin.

Keep the CI `git diff --exit-code` checks. They are the regression guard that
prevents a compiler or pin change from silently shipping stale generated
contracts. Determinism is additionally checked by generating the same inputs
twice and comparing SHA-256 output for contracts, mappings, OpenAPI and SDK
artifacts.

## Alternatives considered

- Manually add `__koko_idl_BigInt` to generated files: rejected because it
  hides codegen drift and is not reproducible.
- Remove the CI generated-diff assertion: rejected because it would permit
  stale contracts to pass.
- Copy the IDL compiler into KokoW: rejected; Koko-IDL owns IDL semantics and
  compiler/code-generation behavior.
- Pin the sibling checkout's dirty working tree: rejected; only the pushed
  remote commit is an acceptable dependency identity.

## Consequences

Contract generation remains an explicit build-time dependency, with UTF-8
string mode unchanged. Generated artifacts now match the compiler output and
the dependency identity is reproducible across CI and local builds. A future
Koko-IDL output change must update the pin and regenerate artifacts in the same
change. Runtime modules do not gain an IDL dependency.

## Migration and rollback

The rollback is to restore the previous Koko-IDL pin and its matching generated
artifacts as one commit. Do not roll back only the generated files or only the
lockfile. The existing `idl-check`, `tools/codegen/check.ts` and CI generated
diff checks must pass after either direction of the migration.
