const std = @import("std");
const w = @import("kokow");

/// Every feature of the application. `kokow generate resource` adds to this
/// list above the marker comment, so keep it.
const modules = .{
    @import("modules/health/module.zig"),
    // kokow:modules
};

pub fn create(allocator: std.mem.Allocator, options: w.ApplicationOptions) !w.Application {
    var app = try w.Application.initWithOptions(allocator, options);
    errdefer app.deinit();
    // Application-wide middleware goes here.
    try app.use(w.logger.middleware);
    inline for (modules) |module| try module.register(&app, allocator);
    // Generated from the routes above: http://127.0.0.1:8080/openapi.json
    try app.serveOpenApi(.{ .title = "API", .version = "0.1.0" });
    // Try the API in a browser. Remove this where it should not be public.
    try w.serveDocs(&app, "/docs");
    return app;
}

test {
    inline for (modules) |module| _ = module;
}
