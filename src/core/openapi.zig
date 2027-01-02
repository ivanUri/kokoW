//! Builds an OpenAPI 3.1 document from the route table.
const std = @import("std");
const routing = @import("../routing/routing.zig");

pub const Info = struct {
    title: []const u8 = "API",
    version: []const u8 = "0.1.0",
    /// Where the document is served.
    path: []const u8 = "/openapi.json",
};

fn string(writer: *std.Io.Writer, value: []const u8) !void {
    try std.json.Stringify.encodeJsonString(value, .{}, writer);
}

/// `/users/:id` is written as `/users/{id}`.
fn template(writer: *std.Io.Writer, pattern: []const u8) !void {
    try writer.writeByte('"');
    var parts = std.mem.splitScalar(u8, pattern[1..], '/');
    while (parts.next()) |part| {
        try writer.writeByte('/');
        if (part.len > 1 and (part[0] == ':' or part[0] == '*')) {
            try writer.print("{{{s}}}", .{part[1..]});
        } else try writer.writeAll(part);
    }
    try writer.writeByte('"');
}

/// Two patterns are one OpenAPI path when only their methods differ.
fn seenBefore(routes: []const routing.Route, index: usize) bool {
    for (routes[0..index]) |previous| if (std.mem.eql(u8, previous.pattern, routes[index].pattern)) return true;
    return false;
}

fn operation(writer: *std.Io.Writer, route: routing.Route) !void {
    try writer.writeByte('{');
    if (route.operation_id) |id| {
        try writer.writeAll("\"operationId\":");
        try string(writer, id);
        try writer.writeByte(',');
    }
    const doc = route.doc;
    if (doc) |value| if (value.summary.len != 0) {
        try writer.writeAll("\"summary\":");
        try string(writer, value.summary);
        try writer.writeByte(',');
    };

    var parameters: usize = 0;
    var parts = std.mem.splitScalar(u8, route.pattern[1..], '/');
    while (parts.next()) |part| {
        if (part.len < 2 or (part[0] != ':' and part[0] != '*')) continue;
        try writer.writeAll(if (parameters == 0) "\"parameters\":[" else ",");
        try writer.writeAll("{\"in\":\"path\",\"required\":true,\"schema\":{\"type\":\"string\"},\"name\":");
        try string(writer, part[1..]);
        try writer.writeByte('}');
        parameters += 1;
    }
    if (parameters != 0) try writer.writeAll("],");

    if (doc) |value| if (value.request_schema) |schema| {
        try writer.print("\"requestBody\":{{\"required\":true,\"content\":{{\"application/json\":{{\"schema\":{s}}}}}}},", .{schema});
    };
    try writer.print("\"responses\":{{\"{d}\":{{\"description\":\"Success\"", .{if (doc) |value| value.status else 200});
    if (doc) |value| if (value.response_schema) |schema| {
        try writer.print(",\"content\":{{\"application/json\":{{\"schema\":{s}}}}}", .{schema});
    };
    try writer.writeAll("}}}");
}

/// The caller owns the returned JSON. The route that serves the document is
/// left out of it.
pub fn generate(allocator: std.mem.Allocator, info: Info, routes: []const routing.Route) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    const writer = &out.writer;
    try writer.writeAll("{\"openapi\":\"3.1.0\",\"info\":{\"title\":");
    try string(writer, info.title);
    try writer.writeAll(",\"version\":");
    try string(writer, info.version);
    try writer.writeAll("},\"paths\":{");
    var paths: usize = 0;
    for (routes, 0..) |route, index| {
        if (std.mem.eql(u8, route.pattern, info.path) or seenBefore(routes, index)) continue;
        if (paths != 0) try writer.writeByte(',');
        paths += 1;
        try template(writer, route.pattern);
        try writer.writeAll(":{");
        var methods: usize = 0;
        for (routes[index..]) |other| {
            if (!std.mem.eql(u8, other.pattern, route.pattern) or other.method == .CONNECT) continue;
            if (methods != 0) try writer.writeByte(',');
            methods += 1;
            var name: [16]u8 = undefined;
            try writer.print("\"{s}\":", .{std.ascii.lowerString(&name, @tagName(other.method))});
            try operation(writer, other);
        }
        try writer.writeByte('}');
    }
    try writer.writeAll("}}");
    return out.toOwnedSlice();
}
