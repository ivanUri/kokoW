//! Public services subsystem entry point.
//!
//! This module owns the service contracts exported to application builders.
//! Values are borrowed and their lifecycle stays with the application owner.
const std = @import("std");
pub const registry = @import("registry.zig");

pub const Entry = registry.Entry;
pub const Registry = registry.Registry;
pub const Scope = registry.Scope;

test "services entry point exposes the registry contract" {
    var value: u32 = 7;
    var services = Registry.init(std.testing.allocator);
    defer services.deinit();
    try services.provide(u32, &value);
    try std.testing.expectEqual(@as(?*u32, &value), services.resolve(u32));
}
