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

fn isParameter(part: []const u8) bool {
    return part.len > 1 and (part[0] == ':' or part[0] == '*');
}

/// `/users/:id` is written as `/users/{id}`.
fn template(writer: *std.Io.Writer, pattern: []const u8) !void {
    try writer.writeByte('"');
    var parts = std.mem.splitScalar(u8, pattern[1..], '/');
    while (parts.next()) |part| {
        try writer.writeByte('/');
        if (isParameter(part)) try writer.writeByte('{');
        try std.json.Stringify.encodeJsonStringChars(if (isParameter(part)) part[1..] else part, .{}, writer);
        if (isParameter(part)) try writer.writeByte('}');
    }
    try writer.writeByte('"');
}

/// OpenAPI treats paths that differ only in parameter names as one path.
fn sameShape(a: []const u8, b: []const u8) bool {
    var left = std.mem.splitScalar(u8, a, '/');
    var right = std.mem.splitScalar(u8, b, '/');
    while (left.next()) |part| {
        const other = right.next() orelse return false;
        if (isParameter(part) != isParameter(other)) return false;
        if (!isParameter(part) and !std.mem.eql(u8, part, other)) return false;
    }
    return right.next() == null;
}

fn hidden(route: routing.Route) bool {
    return if (route.doc) |doc| doc.hidden else false;
}

/// Two patterns are one OpenAPI path when only their methods differ.
fn seenBefore(routes: []const routing.Route, index: usize) bool {
    for (routes[0..index]) |previous| if (!hidden(previous) and sameShape(previous.pattern, routes[index].pattern)) return true;
    return false;
}

/// `pattern` is the one the path is written from, so parameter names match it.
fn operation(writer: *std.Io.Writer, route: routing.Route, pattern: []const u8) !void {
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
    var parts = std.mem.splitScalar(u8, pattern[1..], '/');
    while (parts.next()) |part| {
        if (!isParameter(part)) continue;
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
        if (std.mem.eql(u8, route.pattern, info.path) or hidden(route) or seenBefore(routes, index)) continue;
        if (paths != 0) try writer.writeByte(',');
        paths += 1;
        try template(writer, route.pattern);
        try writer.writeAll(":{");
        var methods: usize = 0;
        var written = std.EnumSet(@TypeOf(route.method)).empty;
        for (routes[index..]) |other| {
            if (!sameShape(other.pattern, route.pattern) or other.method == .CONNECT or hidden(other)) continue;
            if (written.contains(other.method)) continue;
            written.insert(other.method);
            if (methods != 0) try writer.writeByte(',');
            methods += 1;
            var name: [16]u8 = undefined;
            try writer.print("\"{s}\":", .{std.ascii.lowerString(&name, @tagName(other.method))});
            try operation(writer, other, route.pattern);
        }
        try writer.writeByte('}');
    }
    try writer.writeAll("}}");
    return out.toOwnedSlice();
}

test "the document stays valid for patterns that share a path" {
    const handler = struct {
        fn run(_: *@import("../middleware/context.zig").Context) anyerror!@import("../http/root.zig").Response {
            return error.NotFound;
        }
    }.run;
    const json = try generate(std.testing.allocator, .{}, &.{
        .{ .method = .GET, .pattern = "/f/:p", .handler = handler },
        .{ .method = .GET, .pattern = "/f/*rest", .handler = handler },
        .{ .method = .DELETE, .pattern = "/f/:other", .handler = handler },
        .{ .method = .GET, .pattern = "/q\"x", .handler = handler },
    });
    defer std.testing.allocator.free(json);
    const parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, json, .{});
    defer parsed.deinit();
    const paths = parsed.value.object.get("paths").?.object;
    try std.testing.expectEqual(2, paths.count());
    const shared = paths.get("/f/{p}").?.object;
    try std.testing.expectEqual(2, shared.count());
    try std.testing.expectEqualStrings("p", shared.get("delete").?.object.get("parameters").?.array.items[0].object.get("name").?.string);
}
