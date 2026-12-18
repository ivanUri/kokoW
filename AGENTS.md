# KokoW engineering and architecture governance

Read the relevant source, tests and docs before editing. This repository is in
an architecture migration. The canonical target layout is
`docs/architecture/STRUCTURE.md`; the machine-readable contract is
`docs/architecture/MODULE_MATRIX.json`.

## Scope and ownership

- Keep the framework native Zig and dependency-light by default.
- Keep business logic in applications and examples, never in runtime or HTTP
  primitives.
- HTTP primitives own protocol representation and validation. They do not own
  application dispatch, sockets, or business state.
- Routing matches requests without depending on a transport implementation.
- Middleware composes request/response behavior through contracts; it must not
  import socket or listener details.
- Runtime owns transport, connection lifecycle, deadlines, cancellation and
  resource cleanup through dispatch interfaces.
- Contract adapters own IDL-to-application mapping only. Koko IDL owns IDL
  semantics and compiler/code-generation primitives; KokoW must not duplicate
  the IDL compiler.
- Integrations are optional adapters and must not become dependencies of core.

## Required repository shape

The required paths and their current migration status are tracked in
`docs/architecture/MODULE_MATRIX.json`. Do not add a new implementation to a
legacy root module. The following are forbidden implementation locations after
the migration gate is enabled:

- `src/app.zig`
- `src/http.zig`
- `src/router.zig`
- `src/server.zig`
- `src/core/services.zig`

Use `src/root.zig` as the stable public re-export surface. During migration, a
legacy path may remain only as an explicitly marked compatibility facade that
imports the canonical implementation; a second implementation is not allowed.

## Ownership, lifecycle and errors

- Every allocation has one documented owner and one release path. Borrowed
  values must not outlive the owner or cross a worker boundary without an
  explicit contract.
- Constructors either return a fully initialized owner or clean up all partial
  state before returning an error.
- Shutdown is idempotent or explicitly stateful, joins worker/resource owners,
  and preserves the first meaningful error.
- Untrusted input, header/body sizes, queue capacity and recursion must be
  bounded before allocation or dispatch.
- Errors describe the failing boundary and preserve protocol safety. Do not
  turn an unsupported operation into a successful no-op.
- Timeouts and cancellation must be represented by contracts at boundaries;
  transport adapters must not silently discard them.

## Dependency and testing rules

- A module may import only the dependencies listed for it in the module matrix.
- Relative imports are checked by `node scripts/architecture.ts`; standard
  library and external package imports are not treated as repository edges.
- Circular repository imports are prohibited. If a cycle is unavoidable, stop
  and record an ADR before changing code.
- Tests live with the ownership boundary they verify: unit tests for local
  contracts, integration tests for subsystem seams, conformance/security/fuzz
  tests for protocol and hostile input behavior, and e2e tests for runnable
  applications.
- Do not mark an item VERIFIED from configuration alone. Record the command,
  toolchain, platform and actual result in the progress/report document.
- Keep TypeScript for repository automation and demo frontend tooling. Do not
  add Node or npm as a dependency of the native KokoW runtime.

## Change and ADR process

1. Read the target module contract, relevant source/tests and migration report.
2. State the ownership and dependency impact in the change description.
3. Run `node scripts/architecture.ts` before tests; fix every architecture
   violation introduced by the change.
4. For a boundary, dependency, public API, ownership model or required-path
   change, add an ADR under `docs/architecture/adr/` and update
   `STRUCTURE.md`, `MODULE_MATRIX.json` and `MIGRATION_REPORT.md` in the same
   change. The ADR must explain context, decision, alternatives, consequences
   and migration/rollback impact.
5. Run the relevant deterministic tests and record results. Keep commits short
   and coherent; never promote untested code to verified.

Until the migration gaps in the matrix are closed, the architecture job is
expected to fail rather than silently permit further monolithic implementation.
