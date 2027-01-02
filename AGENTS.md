# KokoW engineering and architecture governance

Read the relevant source and tests before editing.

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

## Repository shape

Implementations live in the subsystem directories under `src/`. Use
`src/root.zig` as the stable public re-export surface. Do not add a second
implementation of a subsystem in a root module.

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

- Circular repository imports are prohibited.
- Tests live with the ownership boundary they verify: unit tests for local
  contracts, integration tests for subsystem seams, security tests for hostile
  input behavior.
- Do not claim something is verified from configuration alone. Record the
  command, toolchain, platform and actual result.
- Do not add Node or npm as a dependency of the native KokoW runtime.

## Change process

1. Read the relevant source and tests.
2. State the ownership and dependency impact in the change description.
3. For a public API or ownership model change, describe it in `CHANGELOG.md`.
4. Run `zig build fmt`, `zig build test` and `zig build examples`. Keep
   commits short and coherent; never present untested code as verified.
