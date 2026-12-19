const std = @import("std");
const w = @import("kokow");

// Loopback is owned by the framework facade. Only the local port is configurable.
pub fn port(init: std.process.Init) !u16 {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len > 1) return std.fmt.parseInt(u16, args[1], 10);
    var environment = try w.env.Environment.loadDefault(init.arena.allocator(), init.io, init.minimal.environ);
    defer environment.deinit();
    return if (environment.get("KOKOW_PORT")) |value| std.fmt.parseInt(u16, value, 10) else 8080;
}
