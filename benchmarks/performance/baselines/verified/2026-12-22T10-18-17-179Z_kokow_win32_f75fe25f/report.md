# KokoW Performance Lab run 2026-12-22T10-18-17-179Z_kokow_win32_f75fe25f

- Status: **PASS**
- Profile: `quick`; framework: `kokow`; commit: `553808d298c9b99dea6c4429971615aa86306fde`
- Workloads: 30; valid observations: 30; failed observations: 0
- Host: win32 x64; CPU: AMD Ryzen 9 5900X 12-Core Processor            
- RSS samples: 213; peak RSS: 3911680 bytes

## Measurements

| Workload | Concurrency | Payload | Completed | Requests/s | P50 ms | P95 ms | P99 ms | Errors |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| http.plaintext | 1 | 128 | 635 | 634.83 | 0.247 | 0.368 | 0.935 | 0 |
| http.plaintext | 1 | 128 | 864 | 863.85 | 0.219 | 0.302 | 0.747 | 0 |
| http.plaintext | 1 | 128 | 764 | 763.91 | 0.204 | 0.269 | 0.742 | 0 |
| http.plaintext | 1 | 128 | 739 | 734.74 | 0.211 | 0.294 | 0.854 | 0 |
| http.plaintext | 1 | 128 | 883 | 881.03 | 0.186 | 0.228 | 0.714 | 0 |
| http.json | 1 | 128 | 824 | 823.88 | 0.187 | 0.230 | 0.709 | 0 |
| http.json | 1 | 128 | 859 | 858.86 | 0.183 | 0.234 | 0.690 | 0 |
| http.json | 1 | 128 | 930 | 929.14 | 0.182 | 0.229 | 0.682 | 0 |
| http.json | 1 | 128 | 906 | 905.91 | 0.184 | 0.229 | 0.715 | 0 |
| http.json | 1 | 128 | 1023 | 1022.76 | 0.179 | 0.213 | 0.629 | 0 |
| http.echo | 1 | 128 | 879 | 851.91 | 0.191 | 0.255 | 0.687 | 0 |
| http.echo | 1 | 128 | 946 | 945.93 | 0.185 | 0.232 | 0.585 | 0 |
| http.echo | 1 | 128 | 932 | 931.86 | 0.188 | 0.236 | 0.641 | 0 |
| http.echo | 1 | 128 | 930 | 929.80 | 0.180 | 0.229 | 0.656 | 0 |
| http.echo | 1 | 128 | 987 | 986.72 | 0.180 | 0.214 | 0.623 | 0 |
| routing.parameter | 1 | 128 | 852 | 851.89 | 0.175 | 0.218 | 0.647 | 0 |
| routing.parameter | 1 | 128 | 914 | 908.79 | 0.173 | 0.205 | 0.646 | 0 |
| routing.parameter | 1 | 128 | 871 | 853.52 | 0.179 | 0.224 | 0.673 | 0 |
| routing.parameter | 1 | 128 | 800 | 799.82 | 0.183 | 0.233 | 0.697 | 0 |
| routing.parameter | 1 | 128 | 921 | 915.55 | 0.175 | 0.207 | 0.646 | 0 |
| render.template | 1 | 128 | 929 | 924.97 | 0.174 | 0.206 | 0.630 | 0 |
| render.template | 1 | 128 | 876 | 865.58 | 0.184 | 0.227 | 0.663 | 0 |
| render.template | 1 | 128 | 755 | 746.70 | 0.183 | 0.235 | 0.669 | 0 |
| render.template | 1 | 128 | 954 | 943.78 | 0.172 | 0.208 | 0.632 | 0 |
| render.template | 1 | 128 | 974 | 966.72 | 0.173 | 0.203 | 0.635 | 0 |
| streaming.template | 1 | 128 | 944 | 943.89 | 0.177 | 0.219 | 0.628 | 0 |
| streaming.template | 1 | 128 | 908 | 901.50 | 0.183 | 0.223 | 0.654 | 0 |
| streaming.template | 1 | 128 | 765 | 760.35 | 0.183 | 0.218 | 0.635 | 0 |
| streaming.template | 1 | 128 | 845 | 842.42 | 0.180 | 0.217 | 0.677 | 0 |
| streaming.template | 1 | 128 | 792 | 791.03 | 0.179 | 0.215 | 0.664 | 0 |

## Baseline comparison

Status: **INCONCLUSIVE**

no verified baseline was supplied

## Limitations

Allocation counts and hardware counters are `NOT_MEASURED` by the normal runner. Cross-framework comparisons are excluded unless an adapter is pinned and supported. See `METHODOLOGY.md` and the raw manifest for the complete contract.
