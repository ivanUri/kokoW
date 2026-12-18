//! Contract-boundary tests for versioned KokoW HTTP metadata.
const std = @import("std");
const w = @import("kokow");

test "mapping metadata is versioned and validates HTTP projections" {
    const mapping = w.contract.http.Mapping{
        .version = w.contract.http.current_version,
        .operations = &.{.{
            .operation_id = "echo",
            .idl_operation = "echo",
            .method = .POST,
            .path = "/echo",
            .request_type = "EchoInput",
            .response_type = "EchoOutput",
        }},
    };
    try mapping.validate();
    try std.testing.expectError(error.UnsupportedMappingVersion, (w.contract.http.Mapping{
        .version = w.contract.http.current_version + 1,
        .operations = mapping.operations,
    }).validate());
}

test "JSON mapping applies defaults, preserves optional nulls and reports structured errors" {
    const Input = struct {
        message: []const u8,
        greeting: ?[]const u8,
        nickname: ?[]const u8,
    };
    const fields = [_]w.contract.http.Field{
        .{ .name = "message", .required = true },
        .{ .name = "greeting", .default_json = "\"hello\"" },
        .{ .name = "nickname", .default_json = "null" },
    };
    const parsed = try w.contract.http.parseJson(std.testing.allocator, Input, "{\"message\":\"hi\"}", &fields);
    defer parsed.deinit();
    try std.testing.expectEqualStrings("hello", parsed.value.greeting.?);
    try std.testing.expect(parsed.value.nickname == null);

    try std.testing.expectError(
        error.RequiredFieldMissing,
        w.contract.http.parseJson(std.testing.allocator, Input, "{}", &fields),
    );
    try std.testing.expectError(
        error.UnknownField,
        w.contract.http.parseJson(std.testing.allocator, Input, "{\"message\":\"hi\",\"extra\":true}", &fields),
    );
    const response = try w.contract.http.errorResponse(std.testing.allocator, error.RequiredFieldMissing);
    defer std.testing.allocator.free(response.body);
    try std.testing.expect(std.mem.find(u8, response.body, "missing_field") != null);
}
