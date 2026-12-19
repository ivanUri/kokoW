const std = @import("std");

// Loopback is owned by the framework facade. Only the local port is configurable.
pub fn port(init: std.process.Init) !u16 {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    return if (args.len > 1) std.fmt.parseInt(u16, args[1], 10) else 8080;
}
