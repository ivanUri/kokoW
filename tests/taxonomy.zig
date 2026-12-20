//! Single repository test root for the architecture taxonomy suites.
//!
//! Keeping these imports in one test artifact avoids compiling the complete
//! framework module once per taxonomy directory on constrained CI workers.
comptime {
    _ = @import("unit/contracts.zig");
    _ = @import("unit/observability.zig");
    _ = @import("contract/http_mapping.zig");
    _ = @import("conformance/http1.zig");
    _ = @import("security/boundaries.zig");
    _ = @import("fuzz/http_targets.zig");
}
