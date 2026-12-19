//! Typed application service registry.
//!
//! The registry is non-owning: it owns only its `Entry` table, never the
//! values passed to `provide`. The application owns those values and must keep
//! them alive and synchronized until the registry is deinitialized. A frozen
//! registry is read-only for the remainder of the runtime lifecycle.
const std = @import("std");

pub const Scope = enum {
    application,
    module,
    request,
    transient,
};

pub const Entry = struct {
    type_id: *const anyopaque,
    type_name: []const u8,
    scope: Scope,
    ptr: *anyopaque,
};

fn TypeToken(comptime T: type) type {
    return struct {
        // Address of mutable, type-specific storage is an identity token.
        // Empty functions can be merged by the optimizer in release builds.
        var marker: ?*T = null;
    };
}

fn typeId(comptime T: type) *const anyopaque {
    return @ptrCast(&TypeToken(T).marker);
}

pub const Registry = struct {
    allocator: std.mem.Allocator,
    entries: std.ArrayList(Entry) = .empty,
    frozen: bool = false,
    deinitialized: bool = false,

    pub fn init(allocator: std.mem.Allocator) Registry {
        return .{ .allocator = allocator };
    }

    /// Releases only registry metadata. Registered values remain caller-owned.
    /// Calling deinit twice is harmless; resolving or providing after deinit
    /// is invalid for callers and is guarded on the mutating path.
    pub fn deinit(self: *Registry) void {
        if (self.deinitialized) return;
        self.entries.deinit(self.allocator);
        self.deinitialized = true;
    }

    pub fn provide(self: *Registry, comptime T: type, value: *T) !void {
        return self.provideScoped(T, value, .application);
    }

    /// Stores a borrowed pointer. Only `.application` is implemented in this
    /// batch; unsupported scopes return an explicit error rather than silently
    /// changing lifetime semantics.
    pub fn provideScoped(self: *Registry, comptime T: type, value: *T, scope: Scope) !void {
        if (self.deinitialized) return error.RegistryDeinitialized;
        if (self.frozen) return error.RegistryFrozen;
        if (scope != .application) return error.UnsupportedServiceScope;
        if (self.entries.items.len >= 128) return error.TooManyServices;
        const id = typeId(T);
        for (self.entries.items) |entry| {
            if (entry.type_id == id) return error.DuplicateService;
        }
        try self.entries.append(self.allocator, .{
            .type_id = id,
            .type_name = @typeName(T),
            .scope = scope,
            .ptr = value,
        });
    }

    pub fn resolve(self: *const Registry, comptime T: type) ?*T {
        const id = typeId(T);
        for (self.entries.items) |entry| {
            if (entry.type_id == id) return @ptrCast(@alignCast(entry.ptr));
        }
        return null;
    }

    /// Freezes registration after application construction. This transition is
    /// one-way so runtime dispatch can safely treat the table as immutable.
    pub fn freeze(self: *Registry) void {
        self.frozen = true;
    }
};

test "typed registry uses type identity, rejects duplicate values and freezes" {
    var registry = Registry.init(std.testing.allocator);
    defer registry.deinit();
    var number: u32 = 42;
    try registry.provide(u32, &number);
    try std.testing.expectEqual(@as(?*u32, &number), registry.resolve(u32));
    try std.testing.expectError(error.DuplicateService, registry.provide(u32, &number));
    try std.testing.expectError(error.UnsupportedServiceScope, registry.provideScoped(u64, undefined, .request));
    registry.freeze();
    try std.testing.expectError(error.RegistryFrozen, registry.provide(u64, undefined));
}

test "typed registry distinguishes equal-layout services in optimized builds" {
    const First = struct { value: u32 };
    const Second = struct { value: u32 };
    var one: First = .{ .value = 7 };
    var two: Second = .{ .value = 7 };
    var number: u32 = 7;
    var registry = Registry.init(std.testing.allocator);
    defer registry.deinit();
    try registry.provide(First, &one);
    try registry.provide(Second, &two);
    try registry.provide(u32, &number);
    try std.testing.expectEqual(@as(?*First, &one), registry.resolve(First));
    try std.testing.expectEqual(@as(?*Second, &two), registry.resolve(Second));
    try std.testing.expectEqual(@as(?*u32, &number), registry.resolve(u32));
    try std.testing.expectError(error.DuplicateService, registry.provide(First, &one));
}
