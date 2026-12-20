# ADR-0040: Bounded structured observability writer

Status: Accepted

## Context

KokoW already emitted redacted request metadata through an optional callback and
kept process-local counters in the runtime. Applications still had to duplicate
JSON escaping and decide how to turn that metadata into structured log lines.
The framework must not open files, own stdout/stderr, retain request data or add
a logging dependency to the native runtime.

## Decision

Add a borrowed `StructuredWriter` callback and bounded JSON-line formatting for
request records and framework events. `ObservabilityHooks.record` emits a
request line when the application supplies the writer. Formatting uses a fixed
stack buffer, escapes untrusted string fields, excludes query strings/headers/
bodies and drops an over-size log line without failing the request. The
application owns the writer context, destination, flushing and lifecycle.

## Alternatives

- Add a file/stdout logger to core: rejected because destination ownership and
  deployment policy belong to the application.
- Serialize through an allocator-backed JSON object: rejected because request
  instrumentation must remain bounded and allocation-free.
- Keep only the raw callback: rejected because every application would need to
  reimplement escaping and the redaction contract.

## Consequences

Applications get a deterministic structured JSON-line contract without a new
runtime dependency. Long metadata is not emitted, and the framework cannot
guarantee delivery or durability because those remain writer-owned concerns.
The existing raw request sink remains available for custom formats.

## Migration / rollback

The new `Hooks.structured` field is optional and preserves existing callers.
Applications can ignore it or remove the writer without changing dispatch.
Reverting the formatter removes structured output but does not affect request
handling, metrics or lifecycle ownership.
