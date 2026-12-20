# Delivery roadmap

This file keeps only roadmap work that is still open. Completed framework
contracts and their evidence are recorded in `docs/PROGRESS.md`,
`docs/FEATURE_MATRIX.json` and the architecture ADRs.

## P0 — verification and release gates

- Run native runtime tests on Linux and macOS and resolve the two
  backend-dependent Windows deadline skips.
- Observe the configured coverage-guided fuzz campaign on a Linux runner.
- Establish load budgets on representative workloads and target hardware.
- Exit: native integration and failure-path gates are green, limits and budgets
  are documented, and no public-production claim is made without deployment
  evidence.

## P1 — developer tooling follow-up

- Verify `kokow dev` watch/restart and process cleanup natively on Linux and macOS.
- Verify the `koko-app` container on its target runner.
- Exit: a clean project can use `kokow new`, `dev`, `generate`, `build` and
  `test` with the documented native target matrix.

## P2 — optional application-facing work

- Provide concrete identity providers only as optional integrations; keep
  password policy and credential storage out of the core runtime.
- Add SSR hooks when an application defines their requirements.
- Add non-PostgreSQL drivers, retry policy and backup/recovery tooling as
  optional integrations when an application needs them.
- Complete the Coingloo local integration and record a reproducible benchmark
  if that application remains in scope.
- Publish release and compatibility policy after the native target matrix is
  verified.

HTTP/2, HTTP/3, distributed jobs and other features remain separate scope
decisions. Do not add them only to increase feature counts.
