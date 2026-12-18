//! Contract subsystem entry point.
pub const idl = @import("idl.zig");
pub const http = @import("http.zig");

test {
    _ = idl;
    _ = http;
}
