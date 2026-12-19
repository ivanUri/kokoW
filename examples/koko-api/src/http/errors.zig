const w = @import("kokow");

pub fn text(status: w.Status, message: []const u8) w.Response {
    return w.Response.text(message).withStatus(status);
}

/// Transport errors are structured, intentionally without SQL or credentials.
pub fn handle(ctx: *w.Context, err: anyerror) !w.Response {
    const response: struct { status: w.Status, code: []const u8, message: []const u8 } = switch (err) {
        error.AuthenticationRequired => .{ .status = .unauthorized, .code = "unauthorized", .message = "Valid bearer required" },
        error.InvalidIdempotencyKey => .{ .status = .bad_request, .code = "invalid_idempotency_key", .message = "One valid Idempotency-Key is required" },
        error.IdempotencyConflict => .{ .status = .conflict, .code = "idempotency_conflict", .message = "Idempotency key already used with different input" },
        error.InvalidId => .{ .status = .bad_request, .code = "invalid_id", .message = "Invalid item id" },
        error.InvalidName => .{ .status = .bad_request, .code = "invalid_name", .message = "Name must be valid UTF-8, 1..200 bytes" },
        error.ItemNotFound => .{ .status = .not_found, .code = "not_found", .message = "Item not found" },
        error.DatabaseUnavailable, error.DatabaseQueryFailed => .{ .status = .service_unavailable, .code = "database_unavailable", .message = "Database unavailable" },
        else => .{ .status = .internal_server_error, .code = "internal_error", .message = "Internal server error" },
    };
    return (try w.Response.json(ctx.allocator, w.contract.http.ErrorEnvelope{ .@"error" = .{ .code = response.code, .message = response.message } })).withStatus(response.status);
}
