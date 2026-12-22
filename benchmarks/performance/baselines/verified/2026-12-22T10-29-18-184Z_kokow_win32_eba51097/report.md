# KokoW Performance Lab run 2026-12-22T10-29-18-184Z_kokow_win32_eba51097

- Status: **PASS**
- Profile: `quick`; framework: `kokow`; commit: `7092443ba77fba84daf2ffa6232f36972211d286`
- Workloads: 30; valid observations: 30; failed observations: 0
- Host: win32 x64; CPU: AMD Ryzen 9 5900X 12-Core Processor
- RSS samples: 289; peak RSS: 3907584 bytes

## Measurements

| Workload | Concurrency | Payload | Completed | Requests/s | P50 ms | P95 ms | P99 ms | Errors |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| http.plaintext | 1 | 128 | 704 | 701.29 | 0.238 | 0.347 | 0.811 | 0 |
| http.plaintext | 1 | 128 | 748 | 747.92 | 0.222 | 0.297 | 0.703 | 0 |
| http.plaintext | 1 | 128 | 805 | 787.97 | 0.204 | 0.256 | 0.618 | 0 |
| http.plaintext | 1 | 128 | 896 | 892.11 | 0.195 | 0.281 | 0.597 | 0 |
| http.plaintext | 1 | 128 | 937 | 775.87 | 0.174 | 0.221 | 0.587 | 0 |
| http.json | 1 | 128 | 1008 | 1007.89 | 0.184 | 0.227 | 0.520 | 0 |
| http.json | 1 | 128 | 1129 | 1128.87 | 0.166 | 0.216 | 0.542 | 0 |
| http.json | 1 | 128 | 816 | 809.73 | 0.173 | 0.226 | 0.556 | 0 |
| http.json | 1 | 128 | 1141 | 1127.96 | 0.161 | 0.209 | 0.457 | 0 |
| http.json | 1 | 128 | 1044 | 1043.80 | 0.177 | 0.212 | 0.513 | 0 |
| http.echo | 1 | 128 | 737 | 736.94 | 0.199 | 0.261 | 0.638 | 0 |
| http.echo | 1 | 128 | 1068 | 1060.44 | 0.177 | 0.221 | 0.494 | 0 |
| http.echo | 1 | 128 | 946 | 937.69 | 0.175 | 0.227 | 0.514 | 0 |
| http.echo | 1 | 128 | 847 | 846.96 | 0.182 | 0.240 | 0.570 | 0 |
| http.echo | 1 | 128 | 882 | 881.92 | 0.180 | 0.221 | 0.568 | 0 |
| routing.parameter | 1 | 128 | 904 | 903.83 | 0.179 | 0.216 | 0.509 | 0 |
| routing.parameter | 1 | 128 | 995 | 994.89 | 0.177 | 0.211 | 0.481 | 0 |
| routing.parameter | 1 | 128 | 1047 | 1039.45 | 0.164 | 0.203 | 0.465 | 0 |
| routing.parameter | 1 | 128 | 944 | 924.81 | 0.163 | 0.213 | 0.513 | 0 |
| routing.parameter | 1 | 128 | 978 | 952.93 | 0.176 | 0.226 | 0.503 | 0 |
| render.template | 1 | 128 | 1072 | 1071.92 | 0.163 | 0.211 | 0.547 | 0 |
| render.template | 1 | 128 | 1084 | 1049.68 | 0.164 | 0.204 | 0.528 | 0 |
| render.template | 1 | 128 | 935 | 934.91 | 0.180 | 0.221 | 0.525 | 0 |
| render.template | 1 | 128 | 888 | 887.89 | 0.179 | 0.225 | 0.540 | 0 |
| render.template | 1 | 128 | 860 | 859.97 | 0.179 | 0.226 | 0.564 | 0 |
| streaming.template | 1 | 128 | 1007 | 1006.69 | 0.167 | 0.211 | 0.520 | 0 |
| streaming.template | 1 | 128 | 1076 | 1075.93 | 0.164 | 0.211 | 0.485 | 0 |
| streaming.template | 1 | 128 | 807 | 806.98 | 0.183 | 0.230 | 0.570 | 0 |
| streaming.template | 1 | 128 | 987 | 986.99 | 0.179 | 0.220 | 0.558 | 0 |
| streaming.template | 1 | 128 | 960 | 957.97 | 0.178 | 0.215 | 0.542 | 0 |

## Baseline comparison

Status: **INCONCLUSIVE**

no verified baseline was supplied

## Limitations

Allocation counts and hardware counters are `NOT_MEASURED` by the normal runner. Cross-framework comparisons are excluded unless an adapter is pinned and supported. See `METHODOLOGY.md` and the raw manifest for the complete contract.
