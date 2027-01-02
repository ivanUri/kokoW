//! Route registration contracts and compile-time route groups.
const http = @import("../http/root.zig");
const middleware = @import("../middleware/chain.zig");
const matcher = @import("matcher.zig");
const params = @import("params.zig");
const path = @import("path.zig");

pub const Param = params.Param;
pub const Params = params.Params;
pub const max_params = params.max_params;
pub const validate = matcher.validate;
pub const overlaps = matcher.overlaps;
pub const match = matcher.match;
pub const specificity = matcher.specificity;
pub const ambiguityScore = matcher.ambiguityScore;
pub const decodePath = path.decodePath;
pub const parseQuery = path.parseQuery;
pub const QueryParams = path.QueryParams;

pub const Route = struct {
    method: http.Method,
    pattern: []const u8,
    handler: middleware.Handler,
    operation_id: ?[]const u8 = null,
    name: ?[]const u8 = null,
    middleware: []const middleware.Middleware = &.{},
    /// Request and response description for the generated API document.
    doc: ?*const http.Operation = null,
};

pub const Group = struct {
    prefix: []const u8,
    middleware: []const middleware.Middleware = &.{},

    pub fn route(comptime self: Group, method: http.Method, comptime suffix: []const u8, handler: middleware.Handler, operation_id: ?[]const u8) Route {
        return .{ .method = method, .pattern = self.prefix ++ suffix, .handler = handler, .operation_id = operation_id, .middleware = self.middleware };
    }

    pub fn namedRoute(comptime self: Group, method: http.Method, comptime suffix: []const u8, handler: middleware.Handler, name: []const u8, operation_id: ?[]const u8) Route {
        return .{ .method = method, .pattern = self.prefix ++ suffix, .handler = handler, .operation_id = operation_id, .name = name, .middleware = self.middleware };
    }

    pub fn nested(comptime self: Group, comptime suffix: []const u8, comptime scoped: []const middleware.Middleware) Group {
        return .{ .prefix = self.prefix ++ suffix, .middleware = self.middleware ++ scoped };
    }
};

pub fn group(comptime prefix: []const u8, comptime scoped: []const middleware.Middleware) Group {
    return .{ .prefix = prefix, .middleware = scoped };
}

test "route groups compose prefixes and scoped middleware" {
    const handler = struct {
        fn run(_: *const anyopaque) void {}
    };
    _ = handler;
    const api = comptime group("/api", &.{});
    const v1 = comptime api.nested("/v1", &.{});
    _ = v1;
}
