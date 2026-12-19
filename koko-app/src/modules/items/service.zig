const Repository = @import("repository.zig").Repository;

pub const Service = struct {
    repository: *Repository,
};
