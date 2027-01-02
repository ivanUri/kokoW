const std = @import("std");
const w = @import("kokow");
const app_module = @import("app.zig");

/// Set to `.debug` to also log every connection the server closes.
pub const std_options: std.Options = .{ .log_level = .info };

pub fn main(init: std.process.Init) !void {
    const port = try configuredPort(init);
    // Modules allocate their services here; they live as long as the process.
    var app = try app_module.create(init.arena.allocator(), .{ .port = port });
    defer app.deinit();
    std.log.info("listening on http://127.0.0.1:{d}", .{port});
    try app.runWithSignals(init);
}

/// The first argument, then `KOKOW_PORT` (environment or `.env`), then 8080.
fn configuredPort(init: std.process.Init) !u16 {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len > 1) return std.fmt.parseInt(u16, args[1], 10);
    var environment = try w.env.Environment.loadDefault(init.arena.allocator(), init.io, init.minimal.environ);
    defer environment.deinit();
    return if (environment.get("KOKOW_PORT")) |value| std.fmt.parseInt(u16, value, 10) else 8080;
}

test {
    _ = app_module;
}
