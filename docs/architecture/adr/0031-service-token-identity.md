# ADR 0031: Give each typed service a distinct storage identity

The typed registry previously used addresses of empty functions. An
optimized build could merge identical function bodies, making unrelated
service types report DuplicateService before the API bound its port.

Use the address of addressable mutable storage instantiated separately
for each Zig type. Equality still compares a pointer; no service values
are read, written or owned by the token. Names remain useful metadata but
do not become runtime lookup keys. Registry callers keep the same
provide/resolve contract; Entry's internal token is now an opaque data
pointer rather than a function pointer.

This is independent of web probes or database schema changes. Releases
with the old behavior are not a verified rollback target for optimized
production processes; build a baseline containing this fix before staging
traffic. Tests cover distinct equal-layout types and rejection of a
duplicate registration.
