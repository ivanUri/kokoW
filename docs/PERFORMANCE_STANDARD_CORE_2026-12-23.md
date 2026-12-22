# Performance evidence: standard core HTTP phase

Date: 2026-12-23 (Asia/Bangkok)  
Framework commit: `cb16e22cd902a3b70fc0ab2d59c4716c2893a149`  
Platform: Windows x64, Windows 10.0.19045, Zig 0.17.1, Node v22.23.5  
Host: AMD Ryzen 9 5900X, 24 logical cores  

## Command

```text
node --experimental-strip-types benchmarks/performance/harness/runner.ts --profile standard --framework kokow --workload http.plaintext,http.keepalive,http.json,http.headers,http.echo,http.echo.chunked,http.not-found
```

The phase uses the standard profile unchanged: 30,000 ms measurement,
10,000 ms warm-up, five repetitions, concurrency 1, 128-byte payload,
monitoring on.

## Result

| Field | Value |
|---|---:|
| Status | `PASS` |
| Expected observations | 35 |
| Actual observations | 35 |
| Attempted requests | 7,138,683 |
| Successful requests | 7,138,683 |
| Failed / cancelled / pending | 0 / 0 / 0 |
| Timeout / transport / validation failures | 0 / 0 / 0 |
| Peak RSS | 5,746,688 bytes |
| Peak server CPU | 75.8301% |
| Evidence checksum | `PASS` |
| Repository dirty at capture | `false` |

Workloads covered: plaintext, keep-alive, JSON, declared headers, POST echo,
chunked POST echo and 404 handling. Each workload has five observations.

## Raw evidence

The immutable raw run directory is ignored by Git but remains locally available:

`benchmarks/performance/results/2026-12-22T20-33-31-092Z_kokow_win32_774a98d7`

Important files are `summary.json`, `evidence-validation.json`,
`environment.json`, `configuration.json`, `report.md` and `checksums.sha256`.

This phase is one part of the complete benchmark. Routing/rendering,
streaming, endurance and stress evidence are recorded separately so a partial
or failed phase cannot be mistaken for a complete standard result.
