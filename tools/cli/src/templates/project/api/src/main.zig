const std = @import("std");
const app_module = @import("app.zig");
const config = @import("config.zig");

pub fn main(init: std.process.Init) !void {
    var app = try app_module.create(init.gpa, try config.port(init));
    defer app.deinit();
    try app.run(init);
}

test {
    _ = @import("tests/routes.zig");
}
