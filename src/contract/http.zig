//! Versioned KokoW HTTP mapping metadata.
//!
//! Koko IDL describes data and operation signatures. This module describes
//! the framework-owned HTTP projection of those operations. It intentionally
//! contains metadata and validation only; generation remains in tools/codegen
//! and request dispatch remains in runtime/core.
const std = @import("std");
const http = @import("../http/root.zig");

pub const current_version: u16 = 1;

pub const Field = struct {
    name: []const u8,
    required: bool = false,
    default_json: ?[]const u8 = null,
};

pub const Operation = struct {
    operation_id: []const u8,
    idl_operation: []const u8,
    method: http.Method,
    path: []const u8,
    success_status: http.Status = .ok,
    error_status: http.Status = .bad_request,
    request_type: []const u8,
    response_type: []const u8,
    request_fields: []const Field = &.{},
    /// Names declared by the path template, e.g. `/users/:id`.
    path_params: []const []const u8 = &.{},
    /// Query values are transport metadata and are never parsed as JSON body.
    query_params: []const []const u8 = &.{},

    pub fn validate(self: Operation) !void {
        if (!http.isToken(self.operation_id)) return error.InvalidOperationId;
        if (!http.isToken(self.idl_operation)) return error.InvalidIdlOperation;
        if (self.path.len == 0 or self.path[0] != '/') return error.InvalidPath;
        if (std.mem.findScalar(u8, self.path, '%') != null) return error.EncodedPathUnsupported;
        if (self.request_type.len == 0 or self.response_type.len == 0)
            return error.MissingTypeName;
        if (!isTypeName(self.request_type) or !isTypeName(self.response_type))
            return error.InvalidTypeName;
        if ((self.method == .GET or self.method == .HEAD) and self.request_fields.len != 0)
            return error.BodyNotAllowed;
        var declared_path_params: [16][]const u8 = undefined;
        var declared_count: usize = 0;
        var segments = std.mem.splitScalar(u8, self.path, '/');
        while (segments.next()) |segment| {
            if (segment.len < 2 or (segment[0] != ':' and segment[0] != '*')) continue;
            if (declared_count == declared_path_params.len) return error.TooManyPathParameters;
            const name = segment[1..];
            if (!isTypeName(name)) return error.InvalidPathParameter;
            declared_path_params[declared_count] = name;
            declared_count += 1;
        }
        if (declared_count != self.path_params.len) return error.PathParameterMismatch;
        for (self.path_params) |name| {
            if (!isTypeName(name)) return error.InvalidPathParameter;
            var found = false;
            for (declared_path_params[0..declared_count]) |declared| {
                if (std.mem.eql(u8, name, declared)) found = true;
            }
            if (!found) return error.PathParameterMismatch;
        }
        for (self.query_params) |name| if (!isTypeName(name)) return error.InvalidQueryParameter;
        if (@backingInt(self.success_status) < 200 or @backingInt(self.success_status) >= 300)
            return error.InvalidSuccessStatus;
        if (@backingInt(self.error_status) < 400 or @backingInt(self.error_status) >= 600)
            return error.InvalidErrorStatus;
        for (self.request_fields, 0..) |field, index| {
            if (!isTypeName(field.name)) return error.InvalidFieldName;
            if (field.required and field.default_json != null) return error.RequiredFieldHasDefault;
            if (field.default_json) |default_json| if (default_json.len == 0) return error.EmptyFieldDefault;
            for (self.request_fields[0..index]) |previous| {
                if (std.mem.eql(u8, field.name, previous.name)) return error.DuplicateField;
            }
        }
    }
};

pub const TransportField = struct {
    name: []const u8,
    value: ?[]const u8,
    required: bool = false,
};

pub const RequestError = error{
    InvalidJson,
    InvalidJsonObject,
    RequiredFieldMissing,
    InvalidField,
    UnknownField,
    MissingField,
};

pub const ErrorDetail = struct {
    code: []const u8,
    message: []const u8,
};

pub const ErrorEnvelope = struct {
    @"error": ErrorDetail,
};

/// Parses a generated request after applying KokoW-owned mapping defaults.
/// The returned Parsed value owns its allocations through `allocator`.
pub fn parseJson(
    allocator: std.mem.Allocator,
    comptime T: type,
    body: []const u8,
    fields: []const Field,
) (RequestError || std.json.ParseError(std.json.Scanner))!std.json.Parsed(T) {
    return parseJsonWithTransport(allocator, T, body, fields, &.{});
}

/// Merge transport-owned string values before typed decoding, without letting
/// a JSON body supply or override a path/query field. The returned value owns
/// its strings; absent optional parameters become null (distinct from empty).
pub fn parseJsonWithTransport(
    allocator: std.mem.Allocator,
    comptime T: type,
    body: []const u8,
    fields: []const Field,
    transport: []const TransportField,
) (RequestError || std.json.ParseError(std.json.Scanner))!std.json.Parsed(T) {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const arena_allocator = arena.allocator();
    if (!@import("../http/validation.zig").nestingWithinLimit(body)) return error.InvalidJson;
    var value = std.json.parseFromSliceLeaky(std.json.Value, arena_allocator, body, .{}) catch
        return error.InvalidJson;
    const object = switch (value) {
        .object => |*object| object,
        else => return error.InvalidJsonObject,
    };
    for (transport) |field| {
        if (object.get(field.name) != null) return error.InvalidField;
        if (field.value) |transport_value| {
            try object.put(arena_allocator, field.name, .{ .string = transport_value });
        } else if (field.required) {
            return error.RequiredFieldMissing;
        } else {
            try object.put(arena_allocator, field.name, .null);
        }
    }
    for (fields) |field| {
        if (object.get(field.name) != null) continue;
        if (field.required) return error.RequiredFieldMissing;
        if (field.default_json) |default_json| {
            const default_value = std.json.parseFromSliceLeaky(std.json.Value, arena_allocator, default_json, .{}) catch
                return error.InvalidJson;
            try object.put(arena_allocator, field.name, default_value);
        }
    }
    const normalized = try std.json.Stringify.valueAlloc(allocator, value, .{});
    defer allocator.free(normalized);
    return std.json.parseFromSlice(T, allocator, normalized, .{ .allocate = .alloc_always }) catch |err| switch (err) {
        error.UnknownField => error.UnknownField,
        error.MissingField => error.MissingField,
        else => error.InvalidField,
    };
}

pub fn errorResponse(allocator: std.mem.Allocator, err: anyerror) !http.Response {
    const detail: ErrorDetail = switch (err) {
        error.RequiredFieldMissing, error.MissingField => .{ .code = "missing_field", .message = "A required field is missing" },
        error.UnknownField => .{ .code = "unknown_field", .message = "The request contains an unknown field" },
        error.InvalidField, error.InvalidEnumTag, error.Overflow => .{ .code = "invalid_field", .message = "A field has an invalid value" },
        error.InvalidJson, error.InvalidJsonObject, error.UnexpectedToken, error.InvalidCharacter => .{ .code = "invalid_json", .message = "The request body must be a JSON object" },
        else => .{ .code = "invalid_request", .message = "The request body is invalid" },
    };
    return (try http.Response.json(allocator, ErrorEnvelope{ .@"error" = detail })).withStatus(.bad_request);
}

pub const Mapping = struct {
    version: u16,
    operations: []const Operation,

    pub fn validate(self: Mapping) !void {
        if (self.version != current_version) return error.UnsupportedMappingVersion;
        if (self.operations.len == 0) return error.EmptyMapping;
        for (self.operations, 0..) |operation, index| {
            try operation.validate();
            for (self.operations[0..index]) |previous| {
                if (std.mem.eql(u8, operation.operation_id, previous.operation_id))
                    return error.DuplicateOperationId;
                if (operation.method == previous.method and std.mem.eql(u8, operation.path, previous.path))
                    return error.DuplicateRoute;
            }
        }
    }
};

fn isTypeName(value: []const u8) bool {
    for (value, 0..) |character, index| switch (character) {
        'A'...'Z', 'a'...'z', '_' => {},
        '0'...'9' => if (index == 0) return false,
        else => return false,
    };
    return true;
}

test "HTTP mapping validates version, operation metadata and conflicts" {
    const mapping = Mapping{
        .version = current_version,
        .operations = &.{.{
            .operation_id = "echo",
            .idl_operation = "echo",
            .method = .POST,
            .path = "/echo",
            .request_type = "EchoInput",
            .response_type = "EchoOutput",
            .request_fields = &.{.{ .name = "message", .required = true }},
        }},
    };
    try mapping.validate();
    try std.testing.expectError(error.UnsupportedMappingVersion, (Mapping{ .version = 2, .operations = mapping.operations }).validate());
    try std.testing.expectError(error.DuplicateOperationId, (Mapping{
        .version = current_version,
        .operations = &.{ mapping.operations[0], mapping.operations[0] },
    }).validate());
    var second_route = mapping.operations[0];
    second_route.operation_id = "other";
    try std.testing.expectError(error.DuplicateRoute, (Mapping{
        .version = current_version,
        .operations = &.{ mapping.operations[0], second_route },
    }).validate());
    try std.testing.expectError(error.InvalidTypeName, (Mapping{
        .version = current_version,
        .operations = &.{.{
            .operation_id = "bad",
            .idl_operation = "bad",
            .method = .POST,
            .path = "/bad",
            .request_type = "1Input",
            .response_type = "Output",
        }},
    }).validate());
    try std.testing.expectError(error.RequiredFieldHasDefault, (Mapping{
        .version = current_version,
        .operations = &.{.{
            .operation_id = "bad_default",
            .idl_operation = "bad_default",
            .method = .POST,
            .path = "/bad-default",
            .request_type = "Input",
            .response_type = "Output",
            .request_fields = &.{.{ .name = "value", .required = true, .default_json = "1" }},
        }},
    }).validate());
    try std.testing.expectError(error.BodyNotAllowed, (Mapping{
        .version = current_version,
        .operations = &.{.{
            .operation_id = "bad_get",
            .idl_operation = "bad_get",
            .method = .GET,
            .path = "/bad",
            .request_type = "Input",
            .response_type = "Output",
            .request_fields = &.{.{ .name = "value", .required = true }},
        }},
    }).validate());
    try std.testing.expectError(error.PathParameterMismatch, (Mapping{
        .version = current_version,
        .operations = &.{.{
            .operation_id = "user",
            .idl_operation = "user",
            .method = .GET,
            .path = "/users/:id",
            .request_type = "Input",
            .response_type = "Output",
            .path_params = &.{},
        }},
    }).validate());
    const read = Operation{
        .operation_id = "read_user",
        .idl_operation = "read_user",
        .method = .GET,
        .path = "/users/:id",
        .request_type = "EmptyInput",
        .response_type = "Output",
        .path_params = &.{"id"},
        .query_params = &.{"include"},
    };
    const write = Operation{
        .operation_id = "write_user",
        .idl_operation = "write_user",
        .method = .POST,
        .path = "/users/:id",
        .request_type = "Input",
        .response_type = "Output",
        .path_params = &.{"id"},
        .request_fields = &.{.{ .name = "value", .required = true }},
        .success_status = .no_content,
    };
    try (Mapping{ .version = current_version, .operations = &.{ read, write } }).validate();
}

test "transport fields merge before typed decoding and reject body spoofing" {
    const Input = struct { id: []const u8, include: ?[]const u8 = null, message: []const u8 };
    const fields: []const TransportField = &.{
        .{ .name = "id", .value = "42", .required = true },
        .{ .name = "include", .value = null },
    };
    const parsed = try parseJsonWithTransport(std.testing.allocator, Input, "{\"message\":\"hello\"}", &.{}, fields);
    defer parsed.deinit();
    try std.testing.expectEqualStrings("42", parsed.value.id);
    try std.testing.expectEqualStrings("hello", parsed.value.message);
    try std.testing.expect(parsed.value.include == null);
    try std.testing.expectError(error.InvalidField, parseJsonWithTransport(std.testing.allocator, Input, "{\"id\":\"spoof\",\"message\":\"hello\"}", &.{}, fields));
    try std.testing.expectError(error.RequiredFieldMissing, parseJsonWithTransport(std.testing.allocator, Input, "{\"message\":\"hello\"}", &.{}, &.{.{ .name = "id", .value = null, .required = true }}));
}

test "strings are UTF-8 and a lone surrogate is rejected" {
    const Input = struct { name: []const u8 };
    const parsed = try parseJson(std.testing.allocator, Input, "{\"name\":\"Ti\\u1ebfng Vi\\u1ec7t \\ud83d\\ude00\"}", &.{});
    defer parsed.deinit();
    try std.testing.expectEqualStrings("Ti\u{1ebf}ng Vi\u{1ec7}t \u{1f600}", parsed.value.name);
    try std.testing.expectError(error.InvalidJson, parseJson(std.testing.allocator, Input, "{\"name\":\"\\ud800\"}", &.{}));
}
