//! Integrations subsystem entry point. Concrete vendor adapters remain optional.
pub const adapter = @import("adapter.zig");
pub const database = @import("database.zig");
