const w = @import("kokow");
const contract = @import("watch_contract");
const Service = @import("service.zig").Service;

fn service(ctx: *w.Context) !*Service {
    return ctx.service(Service) orelse error.ShopsServiceUnavailable;
}

pub fn register(ctx: *w.Context, input: contract.CreateShop) !contract.Shop {
    return (try service(ctx)).register(ctx, input);
}

pub fn list(ctx: *w.Context, input: ?contract.EmptyInput) !contract.ShopList {
    return (try service(ctx)).list(ctx, input);
}
