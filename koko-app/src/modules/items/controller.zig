const w = @import("kokow");
const contract = @import("contract");
const Service = @import("service.zig").Service;

fn service(ctx: *w.Context) !*Service {
    return ctx.service(Service) orelse error.ItemsServiceUnavailable;
}

pub fn list(ctx: *w.Context, input: contract.ListItemsInput) !contract.ItemList {
    return (try service(ctx)).list(ctx, input);
}

pub fn create(ctx: *w.Context, input: contract.CreateItem) !contract.Item {
    return (try service(ctx)).create(ctx, input);
}

pub fn get(ctx: *w.Context, input: contract.ItemId) !contract.Item {
    return (try service(ctx)).get(ctx, input.id);
}

pub fn update(ctx: *w.Context, input: contract.UpdateItem) !contract.Item {
    return (try service(ctx)).update(ctx, input);
}

pub fn delete(ctx: *w.Context, input: contract.ItemId) !contract.EmptyOutput {
    try (try service(ctx)).delete(ctx, input.id);
    return .{};
}
