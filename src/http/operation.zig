//! What a route tells the API description about itself. Values are built at
//! compile time from the request and response types.
const std = @import("std");
const validation = @import("validation.zig");
const Status = @import("response.zig").Status;

pub const Operation = struct {
    summary: []const u8 = "",
    /// JSON Schema of the request and response bodies.
    request_schema: ?[]const u8 = null,
    response_schema: ?[]const u8 = null,
    status: u16 = 200,
    /// Left out of the API document.
    hidden: bool = false,
};

/// Builds a static `Operation` from a literal such as
/// `.{ .summary = "Create a user", .body = CreateUser, .response = User, .status = .created }`.
/// `status` is a `Status` or its number.
pub fn describe(comptime spec: anytype) *const Operation {
    const Spec = @TypeOf(spec);
    comptime {
        for (@typeInfo(Spec).@"struct".field_names) |name| {
            if (!std.mem.eql(u8, name, "summary") and !std.mem.eql(u8, name, "body") and
                !std.mem.eql(u8, name, "response") and !std.mem.eql(u8, name, "status") and !std.mem.eql(u8, name, "hidden"))
                @compileError("unknown route description field: " ++ name);
        }
    }
    const Static = struct {
        const value: Operation = .{
            .summary = if (@hasField(Spec, "summary")) spec.summary else "",
            .request_schema = if (@hasField(Spec, "body")) validation.schema(spec.body) else null,
            .response_schema = if (@hasField(Spec, "response")) validation.schema(spec.response) else null,
            .hidden = if (@hasField(Spec, "hidden")) spec.hidden else false,
            .status = if (@hasField(Spec, "status")) statusCode(spec.status) else 200,
        };
    };
    return &Static.value;
}

fn statusCode(comptime status: anytype) u16 {
    return switch (@typeInfo(@TypeOf(status))) {
        .int, .comptime_int => status,
        else => @backingInt(@as(Status, status)),
    };
}

test "description derives schemas from types" {
    const operation = describe(.{ .summary = "make", .body = struct { id: u32 }, .status = 201 });
    try std.testing.expect(std.mem.find(u8, operation.request_schema.?, "\"integer\"") != null);
    try std.testing.expectEqual(201, operation.status);
    try std.testing.expectEqual(null, operation.response_schema);
    try std.testing.expectEqual(201, describe(.{ .status = .created }).status);
}
