//! Route pattern validation and matching, independent of transport.
const std = @import("std");
const http = @import("../http/root.zig");
const params = @import("params.zig");

pub const max_params = params.max_params;
pub const Param = params.Param;
pub const Params = params.Params;

fn isParameter(segment: []const u8) bool {
    return segment.len > 0 and segment[0] == ':';
}

fn isWildcard(segment: []const u8) bool {
    return segment.len > 0 and segment[0] == '*';
}

fn validName(name: []const u8) bool {
    if (name.len == 0) return false;
    for (name, 0..) |c, i| switch (c) {
        'a'...'z', 'A'...'Z', '_' => {},
        '0'...'9' => if (i == 0) return false,
        else => return false,
    };
    return true;
}

pub fn validate(pattern: []const u8) !usize {
    const request = http.Request.init(.GET, pattern, &.{}, "") catch return error.InvalidPattern;
    if (request.path.len != pattern.len or std.mem.findScalar(u8, pattern, '%') != null) return error.InvalidPattern;
    if (pattern.len == 1) return 0;
    var names: [max_params][]const u8 = undefined;
    var count: usize = 0;
    var score: usize = 0;
    var parts = std.mem.splitScalar(u8, pattern[1..], '/');
    while (parts.next()) |part| {
        if (part.len == 0) return error.InvalidPattern;
        if (isWildcard(part)) {
            const name = part[1..];
            if (!validName(name) or count == max_params or parts.next() != null) return error.InvalidPattern;
            for (names[0..count]) |previous| if (std.mem.eql(u8, previous, name)) return error.InvalidPattern;
            names[count] = name;
            count += 1;
            continue;
        }
        if (!isParameter(part)) {
            score += 1;
            continue;
        }
        const name = part[1..];
        if (!validName(name) or count == max_params) return error.InvalidPattern;
        for (names[0..count]) |previous| if (std.mem.eql(u8, previous, name)) return error.InvalidPattern;
        names[count] = name;
        count += 1;
    }
    return score;
}

pub fn overlaps(a: []const u8, b: []const u8) bool {
    var left = std.mem.splitScalar(u8, a[1..], '/');
    var right = std.mem.splitScalar(u8, b[1..], '/');
    while (true) {
        const l = left.next();
        const r = right.next();
        if (l == null or r == null) return l == null and r == null;
        if (isWildcard(l.?) or isWildcard(r.?)) return true;
        if (!isParameter(l.?) and !isParameter(r.?) and !std.mem.eql(u8, l.?, r.?)) return false;
    }
}

/// Higher values win route resolution. Static segments outrank parameters,
/// which outrank a trailing wildcard; earlier segments are weighted more.
pub fn specificity(pattern: []const u8) !usize {
    if (pattern.len == 1) return 0;
    var score: usize = 0;
    var index: usize = 0;
    var parts = std.mem.splitScalar(u8, pattern[1..], '/');
    while (parts.next()) |part| : (index += 1) {
        const weight: usize = if (isWildcard(part)) 1 else if (isParameter(part)) 10 else 100;
        const capacity: usize = max_params;
        score += weight * (capacity - @min(index, capacity - 1));
    }
    return score;
}

/// Shape equality is used only for ambiguity validation. It intentionally
/// ignores segment position so `/a/:id` and `/:name/b` remain an error while
/// parameter routes can coexist with a lower-priority wildcard fallback.
pub fn ambiguityScore(pattern: []const u8) !usize {
    if (pattern.len == 1) return 0;
    var score: usize = 0;
    var parts = std.mem.splitScalar(u8, pattern[1..], '/');
    while (parts.next()) |part| {
        score += if (isWildcard(part)) 1 else if (isParameter(part)) 10 else 100;
    }
    return score;
}

pub fn match(pattern: []const u8, path: []const u8) ?Params {
    if (pattern.len == 0 or path.len == 0 or pattern[0] != '/' or path[0] != '/') return null;
    if (pattern.len == 1 or path.len == 1) return if (pattern.len == path.len) Params{} else null;
    var expected = pattern[1..];
    var actual = path[1..];
    var result: Params = .{};
    while (expected.len != 0) {
        const pattern_end = std.mem.indexOfScalar(u8, expected, '/') orelse expected.len;
        const part = expected[0..pattern_end];
        if (isWildcard(part)) {
            if (actual.len == 0 or result.len == max_params) return null;
            result.values[result.len] = .{ .name = part[1..], .value = actual };
            result.len += 1;
            return result;
        }
        if (actual.len == 0) return null;
        const path_end = std.mem.indexOfScalar(u8, actual, '/') orelse actual.len;
        const value = actual[0..path_end];
        if (value.len == 0) return null;
        if (isParameter(part)) {
            if (result.len == max_params) return null;
            result.values[result.len] = .{ .name = part[1..], .value = value };
            result.len += 1;
        } else if (!std.mem.eql(u8, part, value)) return null;
        if (pattern_end == expected.len) return if (path_end == actual.len) result else null;
        if (path_end == actual.len) return null;
        expected = expected[pattern_end + 1 ..];
        actual = actual[path_end + 1 ..];
    }
    return if (actual.len == 0) result else null;
}

test "matcher validates and matches parameter routes" {
    try std.testing.expectEqual(@as(usize, 2), try validate("/users/:name/show"));
    try std.testing.expectError(error.InvalidPattern, validate("/users/:id/:id"));
    try std.testing.expectEqualStrings("42", match("/users/:id", "/users/42").?.get("id").?);
    try std.testing.expect(overlaps("/a/:id", "/:name/b"));
}

test "matcher captures a trailing wildcard and ranks specificity" {
    const wildcard = match("/assets/*path", "/assets/css/app.css").?;
    try std.testing.expectEqualStrings("css/app.css", wildcard.get("path").?);
    try std.testing.expectEqual(@as(usize, 1), try validate("/assets/*path"));
    try std.testing.expect(!overlaps("/health", "/assets/*path"));
    try std.testing.expect(try specificity("/users/me") > try specificity("/users/:id"));
    try std.testing.expect(try specificity("/users/:id") > try specificity("/users/*rest"));
    try std.testing.expectEqual(try ambiguityScore("/a/:id"), try ambiguityScore("/:name/b"));
    try std.testing.expect(try ambiguityScore("/a/:id") != try ambiguityScore("/a/*rest"));
    try std.testing.expectError(error.InvalidPattern, validate("/assets/*path/css"));
}
