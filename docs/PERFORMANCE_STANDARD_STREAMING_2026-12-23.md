# Performance evidence: standard streaming phase

Date: 2026-12-23 (Asia/Bangkok)  
Framework commit: `abd74c85ba84ee2ba7d4ca300e072ee8f6d82448`  
Platform: Windows x64, Windows 10.0.19045, Zig 0.17.1, Node v22.23.5  
Host: AMD Ryzen 9 5900X, 24 logical cores  

## Command

```text
node --experimental-strip-types benchmarks/performance/harness/runner.ts --profile standard --framework kokow --workload streaming.template,streaming.dynamic
```

The phase uses the standard profile unchanged: 30,000 ms measurement,
10,000 ms warm-up, five repetitions, concurrency 1, 128-byte payload,
monitoring on. `streaming.dynamic` includes the default and `omega` variants.

## Result

| Field | Value |
|---|---:|
| Status | `PASS` |
| Expected observations | 15 |
| Actual observations | 15 |
| Attempted requests | 3,163,879 |
| Successful requests | 3,163,879 |
| Failed / cancelled / pending | 0 / 0 / 0 |
| Timeout / transport / validation failures | 0 / 0 / 0 |
| Average response chunks | 5.67 |
| Response chunk range | 3-9 |
| Peak RSS | 5,664,768 bytes |
| Peak server CPU | 69.7957% |
| Evidence checksum | `PASS` |
| Repository dirty at capture | `false` |

Streaming response validation passed for the template and dynamic variants,
including the Unicode/dynamic `omega` case. The observed chunk counts confirm
incremental transfer rather than only buffered body validation.

## Raw evidence

The immutable raw run directory is ignored by Git but remains locally available:

`benchmarks/performance/results/2026-12-22T21-39-58-175Z_kokow_win32_0edfa57e`

Important files are `summary.json`, `evidence-validation.json`,
`environment.json`, `configuration.json`, `report.md` and `checksums.sha256`.
