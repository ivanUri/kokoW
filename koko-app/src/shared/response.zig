const std = @import("std");
const w = @import("kokow");

pub fn json(allocator: std.mem.Allocator, value: anytype) !w.Response {
    return w.Response.json(allocator, value);
}

pub fn created(allocator: std.mem.Allocator, value: anytype) !w.Response {
    return (try json(allocator, value)).withStatus(.created);
}

pub fn noContent() w.Response {
    return .{ .status = .no_content, .body = "" };
}
