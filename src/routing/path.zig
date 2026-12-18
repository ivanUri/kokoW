//! Bounded path normalization for routing. Reserved delimiters remain encoded
//! so decoding can never change segment boundaries after routing starts.
const std = @import("std");

pub const max_query_params = 32;

pub const QueryParam = struct {
    name: []const u8,
    value: []const u8,
};

pub const QueryParams = struct {
    values: [max_query_params]QueryParam = undefined,
    len: usize = 0,

    pub fn get(self: *const QueryParams, name: []const u8) ?[]const u8 {
        for (self.values[0..self.len]) |value| if (std.mem.eql(u8, value.name, name)) return value.value;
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

fn unreserved(value: u8) bool {
    return switch (value) {
        'a'...'z', 'A'...'Z', '0'...'9', '-', '.', '_', '~' => true,
        else => false,
    };
}

/// Decodes only RFC3986 unreserved bytes. Encoded slash, query and fragment
/// delimiters stay encoded, preserving route segmentation and authority.
pub fn decodePath(raw: []const u8, output: []u8) ![]const u8 {
    if (raw.len == 0 or raw[0] != '/' or raw.len > output.len) return error.InvalidPath;
    var read: usize = 0;
    var write: usize = 0;
    while (read < raw.len) : (read += 1) {
        if (raw[read] != '%') {
            output[write] = raw[read];
            write += 1;
            continue;
        }
        if (read + 2 >= raw.len) return error.InvalidEscape;
        const high = hex(raw[read + 1]) orelse return error.InvalidEscape;
        const low = hex(raw[read + 2]) orelse return error.InvalidEscape;
        const decoded = high * 16 + low;
        if (decoded < 32 or decoded == 127) return error.InvalidPath;
        if (unreserved(decoded)) {
            output[write] = decoded;
            write += 1;
        } else {
            output[write] = '%';
            output[write + 1] = raw[read + 1];
            output[write + 2] = raw[read + 2];
            write += 3;
        }
        read += 2;
    }
    return output[0..write];
}

pub fn parseQuery(query: []const u8, result: *QueryParams) !void {
    result.len = 0;
    if (query.len == 0) return;
    var parts = std.mem.splitScalar(u8, query, '&');
    while (parts.next()) |part| {
        if (part.len == 0 or result.len == max_query_params) return error.QueryLimit;
        const equals = std.mem.indexOfScalar(u8, part, '=') orelse part.len;
        const name = part[0..equals];
        if (name.len == 0) return error.InvalidQuery;
        result.values[result.len] = .{ .name = name, .value = if (equals == part.len) "" else part[equals + 1 ..] };
        result.len += 1;
    }
}

test "path decoder preserves reserved route delimiters" {
    var output: [128]u8 = undefined;
    try std.testing.expectEqualStrings("/users/Alice-1/%2F", try decodePath("/users/%41lice%2D1/%2F", &output));
    try std.testing.expectError(error.InvalidEscape, decodePath("/bad/%xy", &output));
    try std.testing.expectError(error.InvalidPath, decodePath("/bad/%00", &output));
}

test "query parser is bounded and preserves borrowed pairs" {
    var query: QueryParams = .{};
    try parseQuery("page=2&filter=active&empty", &query);
    try std.testing.expectEqualStrings("2", query.get("page").?);
    try std.testing.expectEqualStrings("", query.get("empty").?);
    try std.testing.expect(query.get("missing") == null);
}
