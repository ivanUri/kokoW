# ADR-0043 — Precompressed public assets and bounded upload storage

Status: Accepted

## Context

The web asset manifest already owns public, immutable response bytes and cache
metadata. A compressed variant can reuse that boundary and avoid runtime
compression work or compression of dynamic application responses.
Buffered multipart parsing already enforces per-part limits. Applications
also need a way to persist an accepted part without publishing incomplete
files or using client-supplied names.

## Decision

Allow applications to supply a prebuilt gzip variant for an asset. The manifest
selects between identity and gzip using Accept-Encoding quality values. Both
representations carry Vary and use distinct strong validators. HEAD and 304
follow the selected representation. The manifest borrows both byte slices.
Add a single-blob upload store over a borrowed private directory. It checks
the byte budget before writing, then atomically publishes under a generated
key without overwriting an existing file.

## Alternatives

Dynamic response compression would add CPU and buffering to request dispatch.
A deployment proxy can perform compression when the application cannot supply
prebuilt assets.

## Consequences

Applications produce and embed their own gzip bytes. The asset layer needs no
compressor, filesystem access or new dependency. Only opted-in public static
assets change their negotiation behavior.
Applications retain authorization, content validation, aggregate quotas,
and blob retention. Storage failures are returned to the caller.

## Migration and rollback

Existing manifests can omit the optional field. Removing the compressed slice
restores identity-only serving and its prior validator.
