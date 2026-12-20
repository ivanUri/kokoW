const Repository = @import("repository.zig").Repository;
const w = @import("kokow");
const dto = @import("dto.zig");

pub const Service = struct {
    repository: *Repository,

    pub fn list(self: *const Service, ctx: *w.Context, input: dto.ListItemsInput) ![]dto.Item {
        const options = try dto.ListOptions.parse(input);
        return self.repository.list(ctx, &options);
    }

    pub fn get(self: *const Service, ctx: *w.Context, raw_id: []const u8) !dto.Item {
        return self.repository.get(ctx, try dto.idFromPath(raw_id));
    }

    pub fn create(self: *const Service, ctx: *w.Context, input: dto.CreateItem) !dto.Item {
        try dto.validateName(input.name);
        return self.repository.create(ctx, input.name);
    }

    pub fn update(self: *const Service, ctx: *w.Context, input: dto.UpdateItem) !dto.Item {
        const id = try dto.idFromPath(input.id);
        try dto.validateName(input.name);
        return self.repository.update(ctx, id, input.name);
    }

    pub fn delete(self: *const Service, ctx: *w.Context, raw_id: []const u8) !void {
        try self.repository.delete(ctx, try dto.idFromPath(raw_id));
    }
};
