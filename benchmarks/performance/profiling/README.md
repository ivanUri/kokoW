# Low-level profiling recipes

The normal runner does not claim hardware counters. Run these commands against
the exact binary and manifest recorded by a benchmark run, then attach the
tool output to the run archive.

## Linux

```text
perf stat -d -r 5 -- zig-out/bin/kokow-perf-server 18080
perf record -g --call-graph dwarf -- zig-out/bin/kokow-perf-server 18080
strace -f -c -p <pid>
heaptrack zig-out/bin/kokow-perf-server 18080
```

Unavailable tools are `NOT_MEASURED`; their absence is not a zero counter.

## Windows

Use Windows Performance Recorder with CPU, disk, file I/O, networking and
heap-provider profiles, stop with Windows Performance Recorder, and inspect
the ETL in Windows Performance Analyzer. Record the WPR/WPA versions and
profile command next to the run manifest. ETW provider access is host policy.

## macOS

Use Instruments Time Profiler and Allocations against the pinned binary, with
the run profile and workload arguments recorded in the trace metadata. Record
the Xcode/Instruments version. No macOS allocation or counter value is inferred
from the normal RSS sampler.
