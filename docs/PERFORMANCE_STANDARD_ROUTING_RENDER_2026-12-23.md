# Performance evidence: standard routing and rendering phase

Date: 2026-12-23 (Asia/Bangkok)  
Framework commit: `76445dedf5cb085a4daf1c3fdd975906d4b94d8e`  
Platform: Windows x64, Windows 10.0.19045, Zig 0.17.1, Node v22.23.5  
Host: AMD Ryzen 9 5900X, 24 logical cores  

## Command

```text
node --experimental-strip-types benchmarks/performance/harness/runner.ts --profile standard --framework kokow --workload routing.parameter,routing.wildcard,routing.query,render.template,render.dynamic,render.static,render.buffered.1k,render.buffered.100k
```

The phase uses the standard profile unchanged: 30,000 ms measurement,
10,000 ms warm-up, five repetitions, concurrency 1, 128-byte payload,
monitoring on.

## Result

| Field | Value |
|---|---:|
| Status | `FAIL` (evidence complete) |
| Expected observations | 60 |
| Actual observations | 60 |
| Attempted requests | 10,958,168 |
| Successful requests | 10,958,163 |
| Failed / cancelled / pending | 5 / 0 / 0 |
| Timeout / transport / validation failures | 5 / 0 / 0 |
| Peak RSS | 5,742,592 bytes |
| Peak server CPU | 76.6066% |
| Evidence checksum | `PASS` |
| Repository dirty at capture | `false` |

The five failures were isolated to the default `routing.parameter` workload;
the recorded messages were `request deadline exceeded` and one
`connect ETIMEDOUT`. Alternate route parameters, wildcard routes, query routes,
static rendering, dynamic rendering (including the `omega` variant), and 1K/
100K buffered rendering had zero failures. No validation or transport error was
recorded after connection establishment.

## Raw evidence

The immutable raw run directory is ignored by Git but remains locally available:

`benchmarks/performance/results/2026-12-22T20-58-05-712Z_kokow_win32_cf907924`

Important files are `summary.json`, `evidence-validation.json`,
`environment.json`, `configuration.json`, `report.md` and `checksums.sha256`.

This phase is intentionally retained as `FAIL`; the five timeouts are not
removed or converted into a passing average.
