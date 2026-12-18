//! Configuration owned by the application builder.
const std = @import("std");

pub const Config = struct {
    max_routes: usize = 512,
    max_middleware: usize = 64,
    max_modules: usize = 64,
    max_services: usize = 128,
    max_body_bytes: usize = 1024 * 1024,

    pub fn validate(self: Config) !void {
        if (self.max_routes == 0) return error.InvalidRouteLimit;
        if (self.max_middleware == 0) return error.InvalidMiddlewareLimit;
        if (self.max_modules == 0) return error.InvalidModuleLimit;
        if (self.max_services == 0) return error.InvalidServiceLimit;
        if (self.max_body_bytes == 0) return error.InvalidBodyLimit;
    }
};

test "default configuration is valid" {
    const settings = Config{};
    try settings.validate();
}
