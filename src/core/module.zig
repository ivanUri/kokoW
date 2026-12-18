//! Module dependency graph. Modules configure an application before it freezes.
const std = @import("std");

pub const Definition = struct {
    name: []const u8,
    dependencies: []const []const u8 = &.{},
    configure: ?*const fn (*anyopaque) anyerror!void = null,
};

pub const Registry = struct {
    allocator: std.mem.Allocator,
    modules: std.ArrayList(Definition) = .empty,
    frozen: bool = false,

    pub fn init(allocator: std.mem.Allocator) Registry {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Registry) void {
        self.modules.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn add(self: *Registry, definition: Definition) !void {
        if (self.frozen) return error.ModuleRegistryFrozen;
        if (definition.name.len == 0) return error.InvalidModuleName;
        for (self.modules.items) |existing| {
            if (std.mem.eql(u8, existing.name, definition.name)) return error.DuplicateModule;
        }
        try self.modules.append(self.allocator, definition);
    }

    fn find(self: *const Registry, name: []const u8) ?usize {
        for (self.modules.items, 0..) |definition, index| {
            if (std.mem.eql(u8, definition.name, name)) return index;
        }
        return null;
    }

    fn visit(self: *const Registry, index: usize, marks: []u8, context: *anyopaque) !void {
        if (marks[index] == 2) return;
        if (marks[index] == 1) return error.ModuleDependencyCycle;
        marks[index] = 1;
        const definition = self.modules.items[index];
        for (definition.dependencies) |dependency| {
            const dependency_index = self.find(dependency) orelse return error.MissingModuleDependency;
            try self.visit(dependency_index, marks, context);
        }
        if (definition.configure) |configure_fn| try configure_fn(context);
        marks[index] = 2;
    }

    pub fn configure(self: *Registry, context: *anyopaque) !void {
        if (self.frozen) return error.ModuleRegistryFrozen;
        const marks = try self.allocator.alloc(u8, self.modules.items.len);
        defer self.allocator.free(marks);
        @memset(marks, 0);
        for (self.modules.items, 0..) |_, index| try self.visit(index, marks, context);
        self.frozen = true;
    }
};

test "module registry resolves dependencies and rejects cycles" {
    var registry = Registry.init(std.testing.allocator);
    defer registry.deinit();
    try registry.add(.{ .name = "storage" });
    try registry.add(.{ .name = "tasks", .dependencies = &.{"storage"} });
    try registry.configure(undefined);
    try std.testing.expectError(error.ModuleRegistryFrozen, registry.add(.{ .name = "late" }));

    var cycle = Registry.init(std.testing.allocator);
    defer cycle.deinit();
    try cycle.add(.{ .name = "a", .dependencies = &.{"b"} });
    try cycle.add(.{ .name = "b", .dependencies = &.{"a"} });
    try std.testing.expectError(error.ModuleDependencyCycle, cycle.configure(undefined));
}
