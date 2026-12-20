# Fuzz tests

Run the bounded deterministic cases with `zig build taxonomy-test`.
On Linux with Zig 0.17.1, `zig build taxonomy-test --fuzz=10K
-Doptimize=ReleaseSafe` runs the native coverage-guided request-target
campaign with an explicit iteration limit. `ReleaseSafe` is intentional:
Zig 0.17.1's Debug fuzz instrumentation can produce an empty coverage table
(`pcs_len was zero`) on Linux, while ReleaseSafe retains runtime safety checks
and uses the supported instrumentation path. The installed Windows Zig reports
that its native fuzz mode is unavailable.
