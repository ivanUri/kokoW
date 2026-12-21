const std = @import("std");
const w = @import("kokow");

pub const Detail = struct {
    code: []const u8,
    message: []const u8,
};

pub const Envelope = struct {
    @"error": Detail,
};

pub fn handle(ctx: *w.Context, err: anyerror) !w.Response {
    std.log.err("request failed: {s}", .{@errorName(err)});
    return response(ctx.allocator, err);
}

pub fn response(allocator: std.mem.Allocator, err: anyerror) !w.Response {
    const detail: Detail = switch (err) {
        error.InvalidJson, error.InvalidJsonObject, error.UnexpectedToken => .{ .code = "invalid_json", .message = "The request body must be a JSON object" },
        error.MissingField, error.RequiredFieldMissing => .{ .code = "missing_field", .message = "A required field is missing" },
        error.UnknownField => .{ .code = "unknown_field", .message = "The request contains an unknown field" },
        error.InvalidField, error.InvalidName => .{ .code = "invalid_field", .message = "A request field is invalid" },
        error.NotFound => .{ .code = "not_found", .message = "The requested resource was not found" },
        error.StorageUnavailable => .{ .code = "storage_unavailable", .message = "The application storage is unavailable" },
        else => .{ .code = "internal_error", .message = "The request could not be completed" },
    };
    const status: w.Status = switch (err) {
        error.NotFound => .not_found,
        error.StorageUnavailable => .service_unavailable,
        error.InvalidJson, error.InvalidJsonObject, error.UnexpectedToken, error.MissingField, error.RequiredFieldMissing, error.UnknownField, error.InvalidField, error.InvalidName => .bad_request,
        else => .internal_server_error,
    };
    return (try w.Response.json(allocator, Envelope{ .@"error" = detail })).withStatus(status);
}
