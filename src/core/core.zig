//! Core subsystem entry point.
//!
//! Core defines application assembly, configuration, module lifecycle and the
//! service boundary. It must remain independent from socket/runtime code.
pub const application = @import("application.zig");
pub const builder = @import("builder.zig");
pub const high_level = @import("high_level.zig");
pub const config = @import("config.zig");
pub const env = @import("env.zig");
pub const lifecycle = @import("lifecycle.zig");
pub const module = @import("module.zig");
pub const services = @import("../services/services.zig");

test "core entry point composes the subsystem contracts" {
    _ = application.App;
    _ = builder.Builder;
    _ = high_level.Application;
    _ = config.Config;
    _ = env.Environment;
    _ = lifecycle.Lifecycle;
    _ = module.Registry;
    _ = services.Registry;
}
