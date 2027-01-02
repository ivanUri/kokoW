//! Bounded, borrowed application/x-www-form-urlencoded parser.
//! The caller owns the Form value and its inline storage; returned fields are
//! valid until that value is reused or goes out of scope.
const std = @import("std");
const Request = @import("request.zig").Request;

pub const max_fields = 32;
pub const max_bytes = 4096;

pub const FieldRange = struct { start: usize, len: usize };

/// Field metadata stores offsets so copying a Form copies a self-contained
/// value rather than slices into the old Form's inline storage.
pub const Field = struct {
    name: FieldRange,
    value: FieldRange,
};

pub const Limits = struct {
    max_fields: usize = max_fields,
    max_bytes: usize = max_bytes,
};

pub const Form = struct {
    storage: [max_bytes]u8 = undefined,
    fields: [max_fields]Field = undefined,
    len: usize = 0,
    storage_len: usize = 0,

    fn slice(self: *const Form, range: FieldRange) ?[]const u8 {
        if (range.start > self.storage_len or range.len > self.storage_len - range.start) return null;
        return self.storage[range.start .. range.start + range.len];
    }

    pub fn get(self: *const Form, name: []const u8) ?[]const u8 {
        for (self.fields[0..self.len]) |field| {
            const field_name = self.slice(field.name) orelse continue;
            if (std.mem.eql(u8, field_name, name)) {
                return self.slice(field.value);
            }
        }
        return null;
    }
};

fn hex(value: u8) ?u8 {
    return switch (value) {
        '0'...'9' => value - '0',
        'a'...'f' => value - 'a' + 10,
        'A'...'F' => value - 'A' + 10,
        else => null,
    };
}

/// `multiline` admits the line breaks and tabs a textarea submits; names never do.
fn decodeComponent(component: []const u8, result: *Form, limit: usize, multiline: bool) ![]const u8 {
    const start = result.storage_len;
    var index: usize = 0;
    while (index < component.len) : (index += 1) {
        const character = component[index];
        const decoded = if (character == '+')
            ' '
        else if (character == '%') blk: {
            if (index + 2 >= component.len) return error.InvalidEscape;
            const high = hex(component[index + 1]) orelse return error.InvalidEscape;
            const low = hex(component[index + 2]) orelse return error.InvalidEscape;
            index += 2;
            break :blk high * 16 + low;
        } else character;
        const line_break = decoded == '\r' or decoded == '\n' or decoded == '\t';
        if ((decoded < 0x20 and !(multiline and line_break)) or decoded == 0x7f) return error.InvalidForm;
        if (result.storage_len == limit) return error.ByteLimit;
        result.storage[result.storage_len] = decoded;
        result.storage_len += 1;
    }
    return result.storage[start..result.storage_len];
}

fn mediaType(value: []const u8) []const u8 {
    const end = std.mem.findScalar(u8, value, ';') orelse value.len;
    return std.mem.trim(u8, value[0..end], " \t");
}

/// Parse a complete URL-encoded body. No result is valid after an error; the
/// output value can be safely reused for a later request.
pub fn parse(request: Request, result: *Form, limits: Limits) !void {
    result.len = 0;
    result.storage_len = 0;
    errdefer {
        result.len = 0;
        result.storage_len = 0;
    }
    if (limits.max_fields > result.fields.len or limits.max_bytes > result.storage.len)
        return error.InvalidLimit;
    if (request.body.len > limits.max_bytes) return error.ByteLimit;

    var content_type: ?[]const u8 = null;
    for (request.headers) |header| if (std.ascii.eqlIgnoreCase(header.name, "content-type")) {
        if (content_type != null) return error.DuplicateContentType;
        content_type = header.value;
    };
    const value = content_type orelse return error.MissingContentType;
    if (!std.ascii.eqlIgnoreCase(mediaType(value), "application/x-www-form-urlencoded"))
        return error.InvalidMediaType;

    if (request.body.len == 0) return;

    var parts = std.mem.splitScalar(u8, request.body, '&');
    while (parts.next()) |part| {
        if (part.len == 0 or result.len == limits.max_fields) return error.FieldLimit;
        const equals = std.mem.findScalar(u8, part, '=') orelse part.len;
        const name_start = result.storage_len;
        _ = try decodeComponent(part[0..equals], result, limits.max_bytes, false);
        const name_len = result.storage_len - name_start;
        if (name_len == 0) return error.InvalidForm;
        const value_start = result.storage_len;
        if (equals != part.len) _ = try decodeComponent(part[equals + 1 ..], result, limits.max_bytes, true);
        result.fields[result.len] = .{
            .name = .{ .start = name_start, .len = name_len },
            .value = .{ .start = value_start, .len = result.storage_len - value_start },
        };
        result.len += 1;
    }
}

test "urlencoded form decodes bounded fields without allocation" {
    const request = try Request.init(.POST, "/submit", &.{.{ .name = "Content-Type", .value = "application/x-www-form-urlencoded; charset=utf-8" }}, "name=Alice+Smith&message=a%26b&empty");
    var form: Form = .{};
    try parse(request, &form, .{});
    try std.testing.expectEqualStrings("Alice Smith", form.get("name").?);
    try std.testing.expectEqualStrings("a&b", form.get("message").?);
    try std.testing.expectEqualStrings("", form.get("empty").?);
}

test "urlencoded form rejects malformed, hostile and over-limit input" {
    var form: Form = .{};
    const header_list: []const @import("headers.zig").Header = &.{.{ .name = "content-type", .value = "application/x-www-form-urlencoded" }};
    try std.testing.expectError(error.InvalidEscape, parse(try Request.init(.POST, "/", header_list, "x=%xy"), &form, .{}));
    try std.testing.expectError(error.InvalidForm, parse(try Request.init(.POST, "/", header_list, "x=%00"), &form, .{}));
    try std.testing.expectError(error.FieldLimit, parse(try Request.init(.POST, "/", header_list, "a=1&b=2"), &form, .{ .max_fields = 1 }));
    try std.testing.expectError(error.ByteLimit, parse(try Request.init(.POST, "/", header_list, "abcdef"), &form, .{ .max_bytes = 3 }));
    try std.testing.expectError(error.InvalidMediaType, parse(try Request.init(.POST, "/", &.{.{ .name = "content-type", .value = "text/plain" }}, "a=b"), &form, .{}));
    try std.testing.expectError(error.DuplicateContentType, parse(try Request.init(.POST, "/", &.{ header_list[0], header_list[0] }, "a=b"), &form, .{}));
}

test "form values keep line breaks and names reject them" {
    const header_list: []const @import("headers.zig").Header = &.{.{ .name = "content-type", .value = "application/x-www-form-urlencoded" }};
    var form: Form = .{};
    try parse(try Request.init(.POST, "/", header_list, "message=line1%0D%0Aline2%09x"), &form, .{});
    try std.testing.expectEqualStrings("line1\r\nline2\tx", form.get("message").?);
    try std.testing.expectError(error.InvalidForm, parse(try Request.init(.POST, "/", header_list, "a%0Ab=1"), &form, .{}));
}

test "form clears failed results and remains valid after value copies" {
    const header_list: []const @import("headers.zig").Header = &.{.{ .name = "content-type", .value = "application/x-www-form-urlencoded" }};
    var form: Form = .{};
    try parse(try Request.init(.POST, "/", header_list, "name=Alice"), &form, .{});
    const copied = form;
    try std.testing.expectEqualStrings("Alice", copied.get("name").?);
    try std.testing.expectError(error.InvalidEscape, parse(try Request.init(.POST, "/", header_list, "bad=%"), &form, .{}));
    try std.testing.expectEqual(@as(usize, 0), form.len);
    try std.testing.expectEqualStrings("Alice", copied.get("name").?);
    parse(try Request.init(.POST, "/", &.{}, "name=stale"), &form, .{}) catch |err| {
        try std.testing.expectEqual(error.MissingContentType, err);
    };
    try std.testing.expectEqual(@as(usize, 0), form.len);
}
