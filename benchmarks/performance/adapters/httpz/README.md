# http.zig adapter

This is a pinned, standalone http.zig application adapter. It uses the
upstream `master` commit in `adapter.json`, exposes the Performance Lab route
contract and accepts the runner's port as its first argument.

Build from this directory with:

```text
zig build -Doptimize=ReleaseFast
```

The adapter is `IMPLEMENTED_PENDING_VERIFICATION`: source and dependency lock
are present, but no benchmark number is claimed until build, loopback validators
and a repeatable run all pass on the target platform.
