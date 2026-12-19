const database = @import("../../infrastructure/database/client.zig");

pub const Repository = struct {
    client: *database.Client,

    pub fn isAvailable(self: *const Repository) bool {
        return self.client.isReady();
    }
};
