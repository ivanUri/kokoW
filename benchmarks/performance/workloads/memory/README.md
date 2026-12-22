# Memory workloads

The normal runner samples process RSS and process CPU using the host-specific
monitor. Logical allocation count, allocator-reserved bytes and retained
allocations are `NOT_MEASURED` until an explicit allocator instrument is
attached. Compatible baseline comparison treats a missing peak RSS sample as
`INCONCLUSIVE` and rejects a peak RSS increase above 5%.
