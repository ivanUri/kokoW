# Regression policy

The default gate is throughput -5%, p95 latency +5%, p99 latency +10%, RSS
+5%, any new request/validation error, or a resource-retention signal. The
runner compares only compatible verified baselines and reports `INCONCLUSIVE`
when data, repetitions or environment compatibility are insufficient.
