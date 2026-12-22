# Memory workloads

The normal runner samples process RSS using the host-specific monitor. Logical
allocation count, allocator-reserved bytes and retained allocations are
`NOT_MEASURED` until an explicit allocator instrument is attached.
