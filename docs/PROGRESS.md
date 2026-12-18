# Initial progress ledger

Baseline: 0.1.0-dev, Zig 0.17.1. This ledger tracks initial scope rather than
inventing a percentage for all possible framework capabilities.

| ID | Requirement | State | Evidence |
|---|---|---|---|
| BASE-01 | Package / runnable demo | VERIFIED | build.zig |
| BASE-02 | Request/response and JSON | VERIFIED | src/http.zig tests |
| BASE-03 | Routing & conflicts | VERIFIED | src/router.zig and src/app.zig tests |
| BASE-04 | Middleware & HTTP errors | VERIFIED | src/app.zig tests |
| BASE-05 | Bounded HTTP/1 adapter | VERIFIED | src/server.zig wire tests |
| BASE-06 | Loopback end-to-end | VERIFIED | scripts/smoke.py |
| BASE-07 | Generated Koko IDL typed route | VERIFIED | examples/contracts/echo_test.zig |
| BASE-08 | Native platform CI | CONFIGURED | .github/workflows/ci.yml |
| P0-09 | Deadlines, cancellation and concurrent transport | MISSING | next batch |
| P0-10 | Streaming, chunked framing and keep-alive | MISSING | next batch |
| P0-11 | Fault, fuzz, security and load gates | MISSING | next batch |

A test state may be promoted to VERIFIED only with a recorded command, toolchain,
platform and actual test result; CI configuration is not a passing CI run.


## Local verification — 2026-12-18

Platform: Linux x86_64; official Zig 0.17.1 archive SHA-256 verified before use.

| Command | Result |
|---|---|
| zig build fmt | PASS |
| zig build test --summary all | PASS: 11/11 |
| zig build test -Doptimize=ReleaseSafe --summary all | PASS: 11/11 |
| zig build | PASS: native demo |
| zig build -Dtarget=x86_64-windows-gnu | PASS: cross-compile only |
| zig build -Dtarget=aarch64-macos | PASS: cross-compile only |
| python3 scripts/smoke.py | PASS: 7/7 localhost HTTP checks |
| zig build -Dwith-idl=true idl-check | PASS: 1/1 contract-specific test (two wire cases) |

IDL dependency pinned at 1a238faf5827dce34d6dbd7dffa839b1c3ff459f,
package hash verified with Zig's fetch command. The tested generated contract
drives a native handler; route mapping is still explicit and no automatic REST
generator or V8 binding is claimed.

Remote macOS/Windows CI results and throughput benchmarks are not yet verified.
Production deployment remains blocked by connection concurrency and deadlines,
streaming/framing coverage, load/failure testing, and
security hardening. No library license has been selected by the owner.
