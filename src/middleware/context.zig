//! Request context shared by middleware and application handlers.
const std = @import("std");
const http = @import("../http/root.zig");
const params = @import("../routing/params.zig");
const path = @import("../routing/path.zig");
const services = @import("../services/registry.zig");
const cancellation = @import("../runtime/cancellation.zig");
const deadline = @import("../runtime/deadline.zig");

/// Context borrows request bytes and the service registry. The request arena
/// and registry owner must outlive the handler/middleware chain invocation.
pub const Context = struct {
    allocator: std.mem.Allocator,
    request: http.Request,
    params: params.Params = .{},
    operation_id: ?[]const u8 = null,
    /// Borrowed identity assigned by an authentication middleware. The
    /// security adapter owns authentication semantics; handlers only observe
    /// the current principal for this request.
    principal: ?[]const u8 = null,
    /// Borrowed runtime correlation id. Empty means instrumentation is off.
    request_id: []const u8 = "",
    /// Borrowed trace identifiers; empty when no valid traceparent was sent.
    trace_id: []const u8 = "",
    span_id: []const u8 = "",
    services: ?*const services.Registry = null,
    cancellation: ?*const cancellation.Token = null,
    deadline: ?*const deadline.Deadline = null,
    io: ?std.Io = null,

    pub fn param(self: *const Context, name: []const u8) ?[]const u8 {
        return self.params.get(name);
    }

    /// Looks up a borrowed query value without allocating. Query parsing is
    /// bounded by the routing subsystem's fixed parameter budget.
    pub fn query(self: *const Context, name: []const u8) ?[]const u8 {
        var values: path.QueryParams = .{};
        path.parseQuery(self.request.query, &values) catch return null;
        return values.get(name);
    }

    pub fn service(self: *const Context, comptime T: type) ?*T {
        const registry = self.services orelse return null;
        return registry.resolve(T);
    }

    pub fn check(self: *const Context) !void {
        if (self.cancellation) |token| try token.check();
        if (self.deadline) |value| if (value.when != null)
            try value.check(self.io orelse return error.DeadlineUnavailable);
    }
};

test "context exposes route params without owning request storage" {
    var context: Context = .{ .allocator = std.testing.allocator, .request = undefined };
    context.params.values[0] = .{ .name = "id", .value = "42" };
    context.params.len = 1;
    try std.testing.expectEqualStrings("42", context.param("id").?);
}
