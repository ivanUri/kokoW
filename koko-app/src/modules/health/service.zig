const contract = @import("contract");
const Repository = @import("repository.zig").Repository;

pub const Service = struct {
    repository: *Repository,

    pub fn check(self: *const Service) contract.HealthOutput {
        return .{ .status = self.repository.status() };
    }
};
