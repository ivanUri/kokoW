# Continuation checkpoint

## Completed in this batch

- Locked the canonical subsystem tree in `docs/architecture/STRUCTURE.md` and
  `docs/architecture/MODULE_MATRIX.json`.
- Moved HTTP primitives to `src/http/`, application dispatch to
  `src/core/application.zig`, routing to `src/routing/`, middleware to
  `src/middleware/`, services to `src/services/`, and runtime server/connection
  to `src/runtime/`.
- Removed the legacy implementation files at `src/app.zig`, `src/http.zig`,
  `src/router.zig`, `src/server.zig` and `src/core/services.zig`.
- Preserved the public `kokow` API through `src/root.zig` and added integration
  tests for dispatch, keep-alive and streaming.
- Added `scripts/architecture.ts`, CI enforcement, ADR-0001 and a before/after
  migration report.

## Next safe batch (feature development remains paused)

1. Add an ADR before any boundary or dependency change.
2. Migrate more tests into the taxonomy only when that does not change runtime
   behavior.
3. Define versioned KokoW HTTP mapping metadata and connect one generated
   endpoint; do not modify Koko IDL semantics.
4. Add allocator-failure, hostile-input, fuzz and benchmark gates in a later
   explicitly authorized batch.

## Known blockers

- No TLS, authentication, sessions, rate limiting or storage adapter is
  implemented.
- Browser E2E requires a compatible Chromium executable.
- Cross-platform CI results are not inferred from local macOS tests.
