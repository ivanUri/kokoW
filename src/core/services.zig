//! Small, typed, non-owning service registry.
//!
//! Application singleton pointers are the only implemented scope in this
//! batch. Other scopes fail explicitly instead of silently behaving like a
//! singleton. The application owns values and is responsible for their
//! synchronization and deinitialization.
const std = @import("std");

pub const Scope = enum {
    application,
    module,
    request,
    transient,
};

pub const Entry = struct {
    type_id: *const fn () void,
    type_name: []const u8,
    scope: Scope,
    ptr: *anyopaque,
};

fn TypeToken(comptime T: type) type {
    return struct {
        fn id() void {
            _ = T;
        }
    };
}

fn typeId(comptime T: type) *const fn () void {
    return &TypeToken(T).id;
}

pub const Registry = struct {
    allocator: std.mem.Allocator,
    entries: std.ArrayList(Entry) = .empty,
    frozen: bool = false,
    deinitialized: bool = false,

    pub fn init(allocator: std.mem.Allocator) Registry {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Registry) void {
        if (self.deinitialized) return;
        self.entries.deinit(self.allocator);
        self.deinitialized = true;
    }

    pub fn provide(self: *Registry, comptime T: type, value: *T) !void {
        return self.provideScoped(T, value, .application);
    }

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
