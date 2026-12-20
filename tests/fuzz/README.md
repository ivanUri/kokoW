# Fuzz tests

Run the bounded deterministic cases with `zig build taxonomy-test`.
On Linux with Zig 0.17.1, `zig build taxonomy-test --fuzz=10K` runs the
native coverage-guided request-target campaign with an explicit iteration
limit. The installed Windows Zig reports that its native fuzz mode is
unavailable.
