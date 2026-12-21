const storage = @import("../../infrastructure/storage/kokob/client.zig");
const w = @import("kokow");

pub const Repository = struct {
    client: *storage.Client,

    pub fn status(self: *const Repository) []const u8 {
        return if (self.client.ready()) "ok" else "not_configured";
    }

    pub fn ready(self: *const Repository, _: *w.Context) bool {
        return self.client.ready();
    }
};
