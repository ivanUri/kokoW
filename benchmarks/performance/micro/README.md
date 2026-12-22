# Native microbenchmarks

`main.zig` is a dependency-free, descriptive suite for representative hot-path
operations: request-target parsing, case-insensitive header lookup, route
matching, HTML escaping and output checksum validation. Inputs are runtime
strings and the checksum is emitted so the work cannot be discarded as an
unused constant expression.

Run it with:

```text
zig build perf-micro
```

The JSON result reports nanoseconds/operation, operations/second and bytes
processed. Allocation counts, allocated bytes and hardware counters remain
`NOT_MEASURED` because this lane does not enable an instrumentation allocator or
platform-specific counters. It must not be compared with the HTTP server
throughput lane.
