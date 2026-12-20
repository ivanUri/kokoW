const w = @import("kokow");
const contract = @import("watch_contract");
const Service = @import("service.zig").Service;

fn service(ctx: *w.Context) !*Service {
    return ctx.service(Service) orelse error.ProductsServiceUnavailable;
}

pub fn register(ctx: *w.Context, input: contract.CreateProduct) !contract.Product {
    return (try service(ctx)).register(ctx, input);
}

pub fn list(ctx: *w.Context, input: ?contract.EmptyInput) !contract.ProductList {
    return (try service(ctx)).list(ctx, input);
}
