//! Module dependency graph. Validation is separate from configuration.
const std = @import("std");

pub const Definition = struct {
    name: []const u8,
    dependencies: []const []const u8 = &.{},
    configure: ?*const fn (*anyopaque) anyerror!void = null,
};

pub const Registry = struct {
    allocator: std.mem.Allocator,
    modules: std.ArrayList(Definition) = .empty,
    configuring: bool = false,
    frozen: bool = false,
    deinitialized: bool = false,

    pub fn init(allocator: std.mem.Allocator) Registry {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Registry) void {
        if (self.deinitialized) return;
        self.modules.deinit(self.allocator);
        self.deinitialized = true;
    }

    pub fn add(self: *Registry, definition: Definition) !void {
        if (self.deinitialized) return error.ModuleRegistryDeinitialized;
        if (self.frozen) return error.ModuleRegistryFrozen;
        if (self.configuring) return error.ModuleRegistryConfiguring;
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

    fn visitValidate(self: *const Registry, index: usize, marks: []u8, order: *std.ArrayList(usize), depth: usize) !void {
        if (marks[index] == 2) return;
        if (marks[index] == 1) return error.ModuleDependencyCycle;
        if (depth >= self.modules.items.len and self.modules.items.len != 0) return error.ModuleDependencyDepthExceeded;
        marks[index] = 1;
        const definition = self.modules.items[index];
        for (definition.dependencies, 0..) |dependency, dependency_index| {
            for (definition.dependencies[0..dependency_index]) |previous| {
                if (std.mem.eql(u8, previous, dependency)) return error.DuplicateModuleDependency;
            }
            const dependency_node = self.find(dependency) orelse return error.MissingModuleDependency;
            try self.visitValidate(dependency_node, marks, order, depth + 1);
        }
        marks[index] = 2;
        try order.append(self.allocator, index);
    }

    /// Validates every dependency before any configure callback can run. The
    /// returned order is deterministic: dependency order, then registration
    /// order for otherwise independent modules.
    pub fn validate(self: *const Registry, allocator: std.mem.Allocator) ![]usize {
        if (self.deinitialized) return error.ModuleRegistryDeinitialized;
        if (self.frozen) return error.ModuleRegistryFrozen;
        const marks = try allocator.alloc(u8, self.modules.items.len);
        defer allocator.free(marks);
        @memset(marks, 0);
        var order: std.ArrayList(usize) = .empty;
        errdefer order.deinit(allocator);
        for (self.modules.items, 0..) |_, index| try self.visitValidate(index, marks, &order, 0);
        return order.toOwnedSlice(allocator);
    }

    pub fn configureOrdered(self: *Registry, order: []const usize, context: *anyopaque) !void {
        if (self.deinitialized) return error.ModuleRegistryDeinitialized;
        if (self.frozen) return error.ModuleRegistryFrozen;
        if (order.len != self.modules.items.len) return error.InvalidModuleOrder;
        self.configuring = true;
        defer self.configuring = false;
        for (order) |index| {
            if (self.modules.items[index].configure) |configure_fn| try configure_fn(context);
        }
        self.frozen = true;
    }

    /// Compatibility helper for embedders that do not need to inspect the
    /// validated order. Builder uses validate/configureOrdered separately.
    pub fn configure(self: *Registry, context: *anyopaque) !void {
        const order = try self.validate(self.allocator);
        defer self.allocator.free(order);
        try self.configureOrdered(order, context);
    }
};

test "module registry validates the complete graph before callbacks" {
    const Counter = struct { calls: *usize };
    const callback = struct {
        fn run(raw: *anyopaque) !void {
            const counter: *Counter = @ptrCast(@alignCast(raw));
            counter.calls.* += 1;
        }
    }.run;
    var calls: usize = 0;
    var counter = Counter{ .calls = &calls };
    var registry = Registry.init(std.testing.allocator);
    defer registry.deinit();
    try registry.add(.{ .name = "storage", .configure = callback });
    try registry.add(.{ .name = "tasks", .dependencies = &.{"storage"}, .configure = callback });
    const order = try registry.validate(std.testing.allocator);
    defer std.testing.allocator.free(order);
    try std.testing.expectEqual(@as(usize, 0), calls);
    try registry.configureOrdered(order, &counter);
    try std.testing.expectEqual(@as(usize, 2), calls);
    try std.testing.expectError(error.ModuleRegistryFrozen, registry.add(.{ .name = "late" }));
}

test "module registry rejects missing, duplicate and indirect cyclic dependencies" {
    var missing = Registry.init(std.testing.allocator);
    defer missing.deinit();
    try missing.add(.{ .name = "tasks", .dependencies = &.{"storage"} });
    try std.testing.expectError(error.MissingModuleDependency, missing.validate(std.testing.allocator));

    var duplicate = Registry.init(std.testing.allocator);
    defer duplicate.deinit();
    try duplicate.add(.{ .name = "storage" });
    try duplicate.add(.{ .name = "tasks", .dependencies = &.{ "storage", "storage" } });
    try std.testing.expectError(error.DuplicateModuleDependency, duplicate.validate(std.testing.allocator));

    var cycle = Registry.init(std.testing.allocator);
    defer cycle.deinit();
    try cycle.add(.{ .name = "a", .dependencies = &.{"b"} });
    try cycle.add(.{ .name = "b", .dependencies = &.{"c"} });
    try cycle.add(.{ .name = "c", .dependencies = &.{"a"} });
    try std.testing.expectError(error.ModuleDependencyCycle, cycle.validate(std.testing.allocator));
}

test "module configuration cannot mutate the graph" {
    const callback = struct {
        fn run(raw: *anyopaque) !void {
            const registry: *Registry = @ptrCast(@alignCast(raw));
            try registry.add(.{ .name = "late" });
        }
    }.run;
    var registry = Registry.init(std.testing.allocator);
    defer registry.deinit();
    try registry.add(.{ .name = "root", .configure = callback });
    const order = try registry.validate(std.testing.allocator);
    defer std.testing.allocator.free(order);
    try std.testing.expectError(error.ModuleRegistryConfiguring, registry.configureOrdered(order, &registry));
    try std.testing.expect(!registry.frozen);
}
