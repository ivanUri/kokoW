# Performance Lab adapter packs

Each directory is a self-contained adapter pack. `adapter.json` is the
machine-readable record used by the Performance Lab; `README.md` explains the
upstream pin and local verification command; `server.zig` and `build.zig.zon`
are present when a runnable implementation is checked in.

The pack is separate from KokoW runtime code. It may depend on an upstream
framework, but it may not import `src/` or change the HTTP workload catalog.
The Node runner owns request generation, response validation, monitoring,
result status and checksums.

| Adapter | Status | Upstream pin | Implementation | Evidence |
|---|---|---|---|---|
| `kokow` | IMPLEMENTED | repository source | `server.zig` | verified baseline |
| `httpz` | IMPLEMENTED | `karlseguin/http.zig` `f9ee9988` | source + build lock | v4 contract verified on Windows; no ranking claim |
| `tokamak` | IMPLEMENTED_PENDING_VERIFICATION | `cztomsik/tokamak` `dc869a56` | source + build lock | no promoted number yet |
| `zzz` | BLOCKED | `tardy-org/zzz` `13f604f3` | source + build lock | ReleaseFast blocked on Windows/Zig 0.17.1 |
| `zinc` | BLOCKED | `zon-dev/zinc` `58acaa32` | source + build lock | upstream Windows IOCP is planned |
| `jetzig` | BLOCKED | `jetzig-framework/jetzig` `f114b07d` | manifest/probe notes | nightly + generated app required |
| `zap` | NOT_SUPPORTED | `zigzap/zap` `b12c07dd` | manifest/probe notes | archived, no Windows support |

`IMPLEMENTED_PENDING_VERIFICATION` means source and dependency lock exist, but
the adapter is not promoted as benchmark evidence until the shared structured
build/serve/validate/measure/cleanup pipeline and repeatable run all pass.

All runnable packs target [`workload-contract.json`](workload-contract.json),
which mirrors `WORKLOAD_CONTRACT_VERSION = 4`. The contract includes
request-derived variants, body checksums and observable chunked streaming. A blocked adapter must preserve
the exact reason and the upstream evidence in `adapter.json`; it must not emit
fabricated measurements.
