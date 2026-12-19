//! Web subsystem entry point.
pub const assets = @import("assets.zig");
pub const api_docs = @import("api_docs.zig");
pub const files = @import("files.zig");
test {
    _ = assets;
    _ = api_docs;
    _ = files;
}
