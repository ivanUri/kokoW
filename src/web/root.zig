//! Web subsystem entry point.
pub const assets = @import("assets.zig");
pub const files = @import("files.zig");
test {
    _ = assets;
    _ = files;
}
