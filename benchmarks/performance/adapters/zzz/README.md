# zzz adapter

The manifest pins the official `tardy-org/zzz` source and records the local
probe. The adapter reaches Tardy coroutine code that rejects `ReleaseFast` on
the current Zig 0.17.1 Windows toolchain; using `ReleaseSafe` would change the
optimization contract. The source is retained, but the adapter is `BLOCKED`
until the requested build mode is supported.
