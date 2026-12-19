# ADR 0030: Durable PostgreSQL create receipts and bounded admission

Concurrent clients and multiple app workers can retry an ambiguous create.
A process-local dedupe map would lose state at restart and disagree across
replicas. Instead, atomically reserve (owner, key), create the item and save
the original response in one PostgreSQL transaction. The primary key
serializes concurrent retries. Keep receipts for a 24-hour replay window;
an authorized maintenance job purges old rows in bounded batches.

The application owns this behavior, not the generic database pool.
Authenticated write attempts use the existing in-memory limiter keyed by
principal, not client-supplied proxy headers. This limiter is per-process;
distributed and unauthenticated limits still belong to deployment. The SDK
can preserve one key across a retry without changing the IDL payload.

Migrations 5 and 6 are additive. Do not roll back to a release that can
write without receipts while ongoing callers may retry; freeze writes,
retain receipts and decide the schema compatibility and recovery plan
before switching binaries.
