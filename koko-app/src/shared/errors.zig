const std = @import("std");
const w = @import("kokow");

pub const Detail = struct {
    code: []const u8,
    message: []const u8,
};

pub const Envelope = struct {
    @"error": Detail,
};

pub fn response(allocator: std.mem.Allocator, err: anyerror) !w.Response {
    const detail: Detail = switch (err) {
        error.InvalidJson, error.InvalidJsonObject, error.UnexpectedToken => .{ .code = "invalid_json", .message = "The request body must be a JSON object" },
        error.MissingField, error.RequiredFieldMissing => .{ .code = "missing_field", .message = "A required field is missing" },
        error.UnknownField => .{ .code = "unknown_field", .message = "The request contains an unknown field" },
        error.InvalidField, error.InvalidName => .{ .code = "invalid_field", .message = "A request field is invalid" },
        error.NotFound => .{ .code = "not_found", .message = "The requested resource was not found" },
        error.DatabaseUnavailable => .{ .code = "database_unavailable", .message = "The database is unavailable" },
        else => .{ .code = "internal_error", .message = "The request could not be completed" },
    };
    const status: w.Status = if (std.mem.eql(u8, detail.code, "not_found")) .not_found else if (std.mem.eql(u8, detail.code, "invalid_json") or std.mem.eql(u8, detail.code, "invalid_field") or std.mem.eql(u8, detail.code, "missing_field") or std.mem.eql(u8, detail.code, "unknown_field")) .bad_request else .internal_server_error;
    return (try w.Response.json(allocator, Envelope{ .@"error" = detail })).withStatus(status);
}
