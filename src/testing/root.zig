//! Testing subsystem entry point.
pub const assertions = @import("assertions.zig");
pub const client = @import("client.zig");
pub const TestClient = client.TestClient;
pub const TestResponse = client.Response;

test {
    _ = assertions;
    _ = client;
}
