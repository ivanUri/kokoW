# ADR-0009: Bounded application-keyed rate-limit gate

- Status: accepted
- Date: 2026-12-19
- Scope: `src/security/rate_limit.zig`, middleware/service boundary

## Context

The production checklist requires a bounded admission policy, but KokoW cannot
assume that a request's source address is trustworthy or that one process is
the complete deployment. An unbounded map would also make abuse consume
framework memory.

## Decision

Add a fixed-capacity `Limiter` with an application-provided key and monotonic
clock. Each key receives a fixed request window. Expired entries are reused;
when all entries are active, new keys are rejected with the same `429` response
as an exhausted key. `enforce` resolves a typed `Policy`, fails closed when it
is absent, and emits a stable `Retry-After: 1` header.

KokoW does not extract client IPs, trust forwarding headers, coordinate across
processes, or emit metrics from this gate. Applications select and validate
the key according to their proxy and identity topology.

## Consequences

The framework has deterministic memory use and a testable local admission
boundary. Applications must add distributed storage, key trust rules, tuning,
telemetry and load evidence before claiming production abuse protection.

## Migration and rollback

Applications register a `rate_limit.Policy` and add `rate_limit.enforce` to
middleware. Rollback is removing that middleware and service registration;
the core transport remains unchanged.
