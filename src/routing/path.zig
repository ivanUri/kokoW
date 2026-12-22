//! Bounded path normalization for routing. Reserved delimiters remain encoded
//! so decoding can never change segment boundaries after routing starts.
const std = @import("std");

pub const max_query_params = 32;
pub const max_query_bytes = 4096;

pub const QueryRange = struct { start: usize, len: usize };

/// Query metadata stores offsets instead of slices so copying QueryParams
/// copies a self-contained value rather than pointers into the old storage.
pub const QueryParam = struct {
    name: QueryRange,
    value: QueryRange,
};

pub const QueryParams = struct {
    /// Decoded query bytes are owned by this bounded value for the lifetime of
    /// the request context. Keeping the storage inline avoids a second request
    /// allocation and makes the borrowed slices returned by `get` explicit.
    storage: [max_query_bytes]u8 = undefined,
    values: [max_query_params]QueryParam = undefined,
    len: usize = 0,
    storage_len: usize = 0,

    fn slice(self: *const QueryParams, range: QueryRange) ?[]const u8 {
        if (range.start > self.storage_len or range.len > self.storage_len - range.start) return null;
        return self.storage[range.start .. range.start + range.len];
    }

    pub fn get(self: *const QueryParams, name: []const u8) ?[]const u8 {
        for (self.values[0..self.len]) |value| {
            const field_name = self.slice(value.name) orelse continue;
            if (std.mem.eql(u8, field_name, name)) {
                return self.slice(value.value);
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

fn decodedByte(high: u8, low: u8) ?u8 {
    return (hex(high) orelse return null) * 16 + (hex(low) orelse return null);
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
    result.storage_len = 0;
    errdefer {
        result.len = 0;
        result.storage_len = 0;
    }
    if (query.len == 0) return;
    var parts = std.mem.splitScalar(u8, query, '&');
    while (parts.next()) |part| {
        if (part.len == 0 or result.len == max_query_params) return error.QueryLimit;
        const equals = std.mem.indexOfScalar(u8, part, '=') orelse part.len;
        const name_start = result.storage_len;
        try decodeComponent(part[0..equals], result);
        const name_len = result.storage_len - name_start;
        if (name_len == 0) return error.InvalidQuery;
        const value_start = result.storage_len;
        if (equals != part.len) try decodeComponent(part[equals + 1 ..], result);
        result.values[result.len] = .{
            .name = .{ .start = name_start, .len = name_len },
            .value = .{ .start = value_start, .len = result.storage_len - value_start },
        };
        result.len += 1;
    }
}

fn decodeComponent(component: []const u8, result: *QueryParams) !void {
    var index: usize = 0;
    while (index < component.len) : (index += 1) {
        const character = component[index];
        const decoded = if (character == '+')
            ' '
        else if (character == '%') blk: {
            if (index + 2 >= component.len) return error.InvalidEscape;
            break :blk decodedByte(component[index + 1], component[index + 2]) orelse return error.InvalidEscape;
        } else character;
        if (decoded < 0x20 or decoded == 0x7f) return error.InvalidQuery;
        if (result.storage_len == result.storage.len) return error.QueryLimit;
        result.storage[result.storage_len] = decoded;
        result.storage_len += 1;
        if (character == '%') {
            // The loop index is intentionally advanced after the validated
            // escape; encoded delimiters therefore remain data, not syntax.
            index += 2;
        }
    }
}

test "path decoder preserves reserved route delimiters" {
    var output: [128]u8 = undefined;
    try std.testing.expectEqualStrings("/users/Alice-1/%2F", try decodePath("/users/%41lice%2D1/%2F", &output));
    try std.testing.expectError(error.InvalidEscape, decodePath("/bad/%xy", &output));
    try std.testing.expectError(error.InvalidPath, decodePath("/bad/%00", &output));
}

test "query parser decodes form escapes into bounded owned storage" {
    var query: QueryParams = .{};
    try parseQuery("page=2&filter=active+now&encoded=a%26b%3Dc&empty", &query);
    try std.testing.expectEqualStrings("2", query.get("page").?);
    try std.testing.expectEqualStrings("active now", query.get("filter").?);
    try std.testing.expectEqualStrings("a&b=c", query.get("encoded").?);
    try std.testing.expectEqualStrings("", query.get("empty").?);
    try std.testing.expect(query.get("missing") == null);
    try std.testing.expectError(error.InvalidEscape, parseQuery("bad=%xy", &query));
    try std.testing.expectError(error.InvalidQuery, parseQuery("bad=%00", &query));
}

test "query decoding happens once and preserves literal plus, unicode and delimiters" {
    var query: QueryParams = .{};
    try parseQuery("plus=%2B&space=hello+world&unicode=%E2%98%83&percent=%25&delim=a%26b%3Dc&empty=&repeat=one&repeat=two", &query);
    try std.testing.expectEqualStrings("+", query.get("plus").?);
    try std.testing.expectEqualStrings("hello world", query.get("space").?);
    try std.testing.expectEqualStrings("☃", query.get("unicode").?);
    try std.testing.expectEqualStrings("%", query.get("percent").?);
    try std.testing.expectEqualStrings("a&b=c", query.get("delim").?);
    try std.testing.expectEqualStrings("", query.get("empty").?);
    try std.testing.expectEqual(@as(usize, 8), query.len);
    try std.testing.expectEqualStrings("one", query.get("repeat").?);
}

test "query parser enforces byte and field bounds and clears failed results" {
    var query: QueryParams = .{};
    try parseQuery("ok=value", &query);
    try std.testing.expect(query.get("ok") != null);
    try std.testing.expectError(error.InvalidEscape, parseQuery("bad=%", &query));
    try std.testing.expectEqual(@as(usize, 0), query.len);
    try std.testing.expect(query.get("ok") == null);

    var exact: [max_query_bytes]u8 = undefined;
    @memcpy(exact[0..2], "q=");
    @memset(exact[2..], 'a');
    try parseQuery(&exact, &query);
    try std.testing.expectEqual(max_query_bytes - 2, query.get("q").?.len);
    var too_large: [max_query_bytes + 2]u8 = undefined;
    @memcpy(too_large[0..2], "q=");
    @memset(too_large[2..], 'a');
    try std.testing.expectError(error.QueryLimit, parseQuery(&too_large, &query));
    var too_many: [max_query_params * 2 + 1]u8 = undefined;
    for (0..max_query_params) |index| {
        too_many[index * 2] = 'a';
        too_many[index * 2 + 1] = '&';
    }
    too_many[too_many.len - 1] = 'a';
    try std.testing.expectError(error.QueryLimit, parseQuery(&too_many, &query));
    try std.testing.expectEqual(@as(usize, 0), query.len);
}

test "query params remain valid after value copies" {
    var original: QueryParams = .{};
    try parseQuery("q=hello+world", &original);
    const copied = original;
    try std.testing.expectEqualStrings("hello world", copied.get("q").?);
    original = .{};
    try std.testing.expectEqualStrings("hello world", copied.get("q").?);
}
