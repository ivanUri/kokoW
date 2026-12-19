const w = @import("kokow");
const config = @import("config.zig");

/// Application-owned database boundary. The concrete libpq connection is
/// wired in the PostgreSQL phase; repositories depend on this boundary rather
/// than on a vendor API.
pub const Client = struct {
    settings: config.Config,
    database: ?*w.database.Database = null,

    pub fn init(settings: config.Config) !Client {
        try settings.validate();
        return .{ .settings = settings };
    }

    pub fn isConfigured(self: *const Client) bool {
        return self.settings.enabled();
    }

    pub fn isReady(self: *const Client) bool {
        return self.database != null;
    }
};
