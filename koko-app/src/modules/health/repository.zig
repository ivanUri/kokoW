const database = @import("../../infrastructure/database/client.zig");
const w = @import("kokow");

pub const Repository = struct {
    client: *database.Client,

    pub fn status(self: *const Repository) []const u8 {
        return if (self.client.isReady()) "ok" else "not_configured";
    }

    pub fn ready(self: *const Repository, ctx: *w.Context) bool {
        // A zero-row query verifies both connectivity and installed schema.
        var result = self.client.query(ctx, .{ .sql = "SELECT id FROM koko_app_items LIMIT 0" }) catch return false;
        defer result.deinit();
        return true;
    }
};
