const w = @import("kokow");
const contract = @import("watch_contract");
const Service = @import("service.zig").Service;

fn service(ctx: *w.Context) !*Service {
    return ctx.service(Service) orelse error.PricesServiceUnavailable;
}

pub fn record(ctx: *w.Context, input: contract.RecordPrice) !contract.Price {
    return (try service(ctx)).record(ctx, input);
}

pub fn history(ctx: *w.Context, input: contract.ProductId) !contract.PriceList {
    return (try service(ctx)).history(ctx, input);
}
