const std = @import("std");
const app_module = @import("app.zig");
const settings = @import("config/settings.zig");

pub fn main(init: std.process.Init) !void {
    var configuration = try settings.Settings.load(init);
    defer configuration.deinit();
    var app = try app_module.create(init.gpa, &configuration);
    defer app.deinit();
    try app.run(init);
}

test {
    _ = @import("tests/routes.zig");
    _ = @import("tests/integration.zig");
    _ = @import("infrastructure/database/migrations.zig");
    _ = @import("infrastructure/database/seed.zig");
    _ = @import("modules/items/dto.zig");
}
