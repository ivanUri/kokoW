const std = @import("std");
const w = @import("kokow");
const app_module = @import("app.zig");

/// Set to `.debug` to also log every connection the server closes.
pub const std_options: std.Options = .{ .log_level = .info };

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const migrating = args.len > 1 and std.mem.eql(u8, args[1], "migrate");
    const port = if (migrating) 8080 else try configuredPort(init);
    // Modules allocate their services here; they live as long as the process.
    var app = try app_module.create(init.arena.allocator(), .{ .port = port });
    defer app.deinit();
    if (migrating) return migrate(&app, args[2..]);
    std.log.info("listening on http://127.0.0.1:{d}", .{port});
    try app.runWithSignals(init);
}

/// `migrate` applies what is pending; `migrate down <version>` returns to it.
fn migrate(app: *w.Application, args: []const [:0]const u8) !void {
    const setup = app.resolve(w.DatabaseSetup) orelse return error.NoDatabaseModule;
    const target: ?u64 = if (args.len == 0) null else if (args.len == 2 and std.mem.eql(u8, args[0], "down"))
        try std.fmt.parseInt(u64, args[1], 10)
    else
        return error.InvalidMigrateArguments;
    try setup.database.start();
    defer setup.database.stop() catch {};
    if (target) |version| {
        std.log.info("rolled back {d} migration(s)", .{try setup.database.rollback(setup.migrations, version)});
    } else std.log.info("applied {d} migration(s)", .{try setup.database.migrate(setup.migrations)});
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
