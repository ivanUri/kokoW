# KokoW Performance Lab run 2026-12-22T10-58-14-526Z_kokow_win32_8bf31bec

- Status: **PASS**
- Profile: `quick`; framework: `kokow`; commit: `1117b2084615e31d4d18881321926792c6e2b371`
- Workloads: 40; valid observations: 40; failed observations: 0
- Host: win32 x64; CPU: AMD Ryzen 9 5900X 12-Core Processor
- RSS samples: 393; peak RSS: 3907584 bytes
- CPU samples: 353; peak CPU: 38.36536926923622% (100% = one logical core)
- First valid response startup: 766.752800000002 ms median

## Measurements

| Workload | Concurrency | Payload | Completed | Requests/s | P50 ms | P95 ms | P99 ms | Errors |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| http.plaintext | 1 | 128 | 669 | 657.28 | 0.250 | 0.335 | 0.878 | 0 |
| http.plaintext | 1 | 128 | 759 | 727.51 | 0.219 | 0.287 | 0.645 | 0 |
| http.plaintext | 1 | 128 | 789 | 788.86 | 0.210 | 0.289 | 0.642 | 0 |
| http.plaintext | 1 | 128 | 768 | 768.00 | 0.205 | 0.276 | 0.650 | 0 |
| http.plaintext | 1 | 128 | 956 | 941.31 | 0.190 | 0.231 | 0.573 | 0 |
| http.json | 1 | 128 | 841 | 837.82 | 0.189 | 0.246 | 0.684 | 0 |
| http.json | 1 | 128 | 977 | 942.06 | 0.184 | 0.233 | 0.589 | 0 |
| http.json | 1 | 128 | 1070 | 1062.87 | 0.171 | 0.204 | 0.547 | 0 |
| http.json | 1 | 128 | 936 | 926.44 | 0.177 | 0.220 | 0.540 | 0 |
| http.json | 1 | 128 | 1108 | 1091.01 | 0.170 | 0.207 | 0.558 | 0 |
| http.echo | 1 | 128 | 879 | 871.35 | 0.199 | 0.262 | 0.616 | 0 |
| http.echo | 1 | 128 | 763 | 754.38 | 0.193 | 0.232 | 0.585 | 0 |
| http.echo | 1 | 128 | 857 | 853.11 | 0.183 | 0.217 | 0.541 | 0 |
| http.echo | 1 | 128 | 1015 | 1001.85 | 0.181 | 0.213 | 0.564 | 0 |
| http.echo | 1 | 128 | 891 | 890.98 | 0.178 | 0.215 | 0.566 | 0 |
| http.headers | 1 | 128 | 1007 | 1002.28 | 0.179 | 0.212 | 0.536 | 0 |
| http.headers | 1 | 128 | 963 | 962.99 | 0.180 | 0.219 | 0.571 | 0 |
| http.headers | 1 | 128 | 973 | 972.93 | 0.179 | 0.224 | 0.540 | 0 |
| http.headers | 1 | 128 | 1008 | 1005.69 | 0.175 | 0.220 | 0.557 | 0 |
| http.headers | 1 | 128 | 786 | 785.51 | 0.176 | 0.206 | 0.593 | 0 |
| routing.parameter | 1 | 128 | 1036 | 1016.71 | 0.172 | 0.212 | 0.554 | 0 |
| routing.parameter | 1 | 128 | 1046 | 1045.98 | 0.176 | 0.216 | 0.561 | 0 |
| routing.parameter | 1 | 128 | 778 | 775.57 | 0.176 | 0.211 | 0.498 | 0 |
| routing.parameter | 1 | 128 | 971 | 965.35 | 0.176 | 0.210 | 0.566 | 0 |
| routing.parameter | 1 | 128 | 1102 | 1101.83 | 0.175 | 0.212 | 0.512 | 0 |
| routing.query | 1 | 128 | 922 | 921.85 | 0.175 | 0.230 | 0.532 | 0 |
| routing.query | 1 | 128 | 955 | 946.44 | 0.175 | 0.208 | 0.498 | 0 |
| routing.query | 1 | 128 | 1009 | 1008.95 | 0.176 | 0.207 | 0.541 | 0 |
| routing.query | 1 | 128 | 1010 | 1009.91 | 0.175 | 0.214 | 0.558 | 0 |
| routing.query | 1 | 128 | 954 | 952.86 | 0.171 | 0.203 | 0.570 | 0 |
| render.template | 1 | 128 | 893 | 888.83 | 0.171 | 0.205 | 0.562 | 0 |
| render.template | 1 | 128 | 1025 | 1013.90 | 0.177 | 0.215 | 0.535 | 0 |
| render.template | 1 | 128 | 792 | 791.97 | 0.178 | 0.225 | 0.645 | 0 |
| render.template | 1 | 128 | 1024 | 1023.85 | 0.173 | 0.216 | 0.563 | 0 |
| render.template | 1 | 128 | 991 | 983.84 | 0.169 | 0.204 | 0.556 | 0 |
| streaming.template | 1 | 128 | 675 | 662.51 | 0.216 | 0.297 | 0.683 | 0 |
| streaming.template | 1 | 128 | 885 | 869.19 | 0.199 | 0.273 | 0.605 | 0 |
| streaming.template | 1 | 128 | 935 | 932.87 | 0.190 | 0.262 | 0.556 | 0 |
| streaming.template | 1 | 128 | 877 | 876.93 | 0.185 | 0.228 | 0.570 | 0 |
| streaming.template | 1 | 128 | 1003 | 1002.82 | 0.179 | 0.225 | 0.580 | 0 |

## Baseline comparison

Status: **INCONCLUSIVE**

no verified baseline was supplied
RSS regression: NOT_MEASURED

## Limitations

Allocation counts and hardware counters are `NOT_MEASURED` by the normal runner. Cross-framework comparisons are excluded unless an adapter is pinned and supported. See `METHODOLOGY.md` and the raw manifest for the complete contract.
