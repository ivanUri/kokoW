//! Web subsystem entry point.
pub const assets = @import("assets.zig");
pub const api_docs = @import("api_docs.zig");
pub const files = @import("files.zig");
pub const uploads = @import("uploads.zig");
pub const template = @import("template.zig");
pub const seo = @import("seo.zig");
pub const compression = @import("compression.zig");
pub const explorer = @import("explorer.zig");
test {
    _ = assets;
    _ = api_docs;
    _ = files;
    _ = uploads;
    _ = template;
    _ = seo;
    _ = compression;
}
