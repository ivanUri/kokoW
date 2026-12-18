//! Compiled route order used by immutable Runtime instances.
const std = @import("std");
const router = @import("router.zig");

pub const Index = struct {
    allocator: std.mem.Allocator,
    order: []usize,

    pub fn init(allocator: std.mem.Allocator, routes: []const router.Route) !Index {
        const order = try allocator.alloc(usize, routes.len);
        errdefer allocator.free(order);
        for (routes, 0..) |_, index| order[index] = index;
        var right = order.len;
        while (right > 1) {
            right -= 1;
            var index: usize = 0;
            while (index < right) : (index += 1) {
                const left_score = try router.specificity(routes[order[index]].pattern);
                const right_score = try router.specificity(routes[order[index + 1]].pattern);
                if (right_score > left_score) std.mem.swap(usize, &order[index], &order[index + 1]);
            }
        }
        return .{ .allocator = allocator, .order = order };
    }

    pub fn deinit(self: *Index) void {
        self.allocator.free(self.order);
        self.* = undefined;
    }
};

test "compiled route index orders static routes before parameters and wildcards" {
    const handler = struct {
        fn run(_: *@import("../middleware/context.zig").Context) !@import("../http/root.zig").Response {
            return @import("../http/root.zig").Response.text("ok");
        }
    };
    const routes: []const router.Route = &.{
        .{ .method = .GET, .pattern = "/files/*path", .handler = handler.run },
        .{ .method = .GET, .pattern = "/files/:name", .handler = handler.run },
        .{ .method = .GET, .pattern = "/files/static", .handler = handler.run },
    };
    var index = try Index.init(std.testing.allocator, routes);
    defer index.deinit();
    try std.testing.expectEqual(@as(usize, 2), index.order[0]);
    try std.testing.expectEqual(@as(usize, 1), index.order[1]);
    try std.testing.expectEqual(@as(usize, 0), index.order[2]);
}
