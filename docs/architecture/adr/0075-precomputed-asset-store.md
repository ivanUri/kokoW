# ADR-0075: Precomputed asset digests and startup asset store

## Status

Accepted.

## Context

`web.assets.Bundle.respond` computed SHA-256 of the selected representation on
every request, including requests answered with 304. Compressed delivery also
required the application to produce gzip bytes with its own build step, so
applications with runtime-rendered but unchanging pages served them
uncompressed and without validators. A manifest of about ten files exceeded the
default compile-time branch quota.

## Decision

- `assets.handler` computes each digest once and shares it between request
  threads through an atomic slot. It sets its own compile-time branch quota.
- `assets.Store` copies a list of files at startup, hashes them, and adds a gzip
  representation for text, JSON, XML and JavaScript bodies of 1 KiB or more when
  it is smaller. It uses the Zig standard library compressor.
- A `Store` request carrying `v=<assets.version(bytes)>` is answered with the
  immutable cache policy. Any other value keeps the file's own policy.
- `Bundle.respond` is unchanged in behavior for callers that build bundles per
  request.

## Alternatives

- Hashing at compile time: rejected because hashing font-sized files at
  compile time is very slow.
- Compressing per response: rejected because it spends CPU on every request for
  bytes that do not change.

## Consequences and migration

The store owns a copy of its files and roughly their gzip size, and adds
startup work proportional to total bytes. Existing APIs keep working; adopting
`Store` is optional. Rollback is removing the `Store` use and reverting this
change.
