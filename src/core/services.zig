//! Small, typed, non-owning service registry.
//!
//! A service is registered as a pointer owned by the application. The
//! registry stores no hidden allocation and never deinitializes the value.
//! This deliberately avoids runtime reflection and string-based construction;
//! the type is selected at each call site with comptime T.
const std = @import("std");

pub const Entry = struct {
    type_name: []const u8,
    ptr: *anyopaque,
};

pub const Registry = struct {
    allocator: std.mem.Allocator,
    entries: std.ArrayList(Entry) = .empty,
    frozen: bool = false,

    pub fn init(allocator: std.mem.Allocator) Registry {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Registry) void {
        self.entries.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn provide(self: *Registry, comptime T: type, value: *T) !void {
        if (self.frozen) return error.RegistryFrozen;
        if (self.entries.items.len >= 128) return error.TooManyServices;
        const type_name = @typeName(T);
        for (self.entries.items) |entry| {
            if (std.mem.eql(u8, entry.type_name, type_name)) return error.DuplicateService;
        }
        try self.entries.append(self.allocator, .{
            .type_name = type_name,
            .ptr = value,
        });
    }

    pub fn resolve(self: *const Registry, comptime T: type) ?*T {
        const type_name = @typeName(T);
        for (self.entries.items) |entry| {
            if (std.mem.eql(u8, entry.type_name, type_name))
                return @ptrCast(@alignCast(entry.ptr));
        }
        return null;
    }

    pub fn freeze(self: *Registry) void {
        self.frozen = true;
    }
};

test "typed registry rejects duplicate values and freezes" {
    var registry = Registry.init(std.testing.allocator);
    defer registry.deinit();
    var number: u32 = 42;
    try registry.provide(u32, &number);
    try std.testing.expectEqual(@as(?*u32, &number), registry.resolve(u32));
    try std.testing.expectError(error.DuplicateService, registry.provide(u32, &number));
    registry.freeze();
    try std.testing.expectError(error.RegistryFrozen, registry.provide(u64, undefined));
}
