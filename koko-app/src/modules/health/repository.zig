const database = @import("../../infrastructure/database/client.zig");

pub const Repository = struct {
    client: *database.Client,

    pub fn status(self: *const Repository) []const u8 {
        return if (self.client.isReady()) "ok" else "not_configured";
    }
};
