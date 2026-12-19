# ADR-0023: Public asset manifests and buffered multipart parsing

## Context
The web subsystem provided metadata only; examples wrote separate handlers
for every file. Applications also lacked a native multipart form decoder.

## Decision
Keep static response selection in web/assets, using a compile-time manifest
(or validated borrowed Bundle) of absolute URLs, MIME types, content and
explicit cache policy. Exact manifest lookup never opens a file; path
traversal cannot map to disk. HEAD uses transport semantics; conditional GET
and HEAD use entity tags and return 304 without a body.
Put multipart/form-data parsing in http/multipart; it consumes a bounded
request, borrows bytes into caller-owned part slots and has independent
part/header limits. No filesystem, socket or application dependencies.

## Alternatives
Directory-based file serving is useful for dynamic assets but requires
platform-specific symlink and filesystem confinement policies. A streaming
multipart decoder would require a different request-body lifetime and
backpressure contract. Neither is implied by the buffered API.

## Consequences
Taskboard uses the manifest with conditional CSS/JS cache validation.
Malformed, truncated and oversized forms fail; applications validate MIME,
permissions, quota and storage filenames. File-backed streaming, range
requests, nested MIME and extended filename encoding remain outside this
bounded browser-form subset.

## Migration and rollback
Legacy Asset metadata remains compatible. Existing handlers are unchanged;
Taskboard can revert to its three original handlers if necessary. Multipart
is an opt-in primitive and can be removed without changing dispatch.

## Status
Accepted.
