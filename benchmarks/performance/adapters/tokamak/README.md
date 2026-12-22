# Tokamak adapter

This is a pinned Tokamak application adapter using Tokamak's native route and
response APIs. The source accepts the runner's port as its first argument and
keeps application logic inside this pack.

Build from this directory with:

```text
zig build -Doptimize=ReleaseFast
```

The adapter is `IMPLEMENTED_PENDING_VERIFICATION` until a full loopback
contract run is recorded. A source checkout alone is not benchmark evidence.
