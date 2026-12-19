const contract = @import("contract");
const mapping = @import("mapping");

fn health(_: ?contract.HealthInput) contract.HealthOutput {
    return .{ .status = "ok" };
}

pub const route = mapping.route(health);
