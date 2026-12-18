//! Immutable route table. Route patterns are literal segments or :parameters.
const std = @import("std");
const http = @import("http.zig");

pub const max_params = 16;

pub const Param = struct { name: []const u8, value: []const u8 };

pub const Params = struct {
    values: [max_params]Param = undefined,
    len: usize = 0,

    pub fn get(self: *const Params, name: []const u8) ?[]const u8 {
        for (self.values[0..self.len]) |p| {
            if (std.mem.eql(u8, p.name, name)) return p.value;
        }
        return null;
    }
};

fn isParameter(segment: []const u8) bool {
    return segment.len > 0 and segment[0] == ':';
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
    const r = http.Request.init(.GET, pattern, &.{}, "") catch return error.InvalidPattern;
    if (r.path.len != pattern.len or std.mem.findScalar(u8, pattern, '%') != null) return error.InvalidPattern;
    if (pattern.len == 1) return 0;

    var params: [max_params][]const u8 = undefined;
    var count: usize = 0;
    var score: usize = 0;
    var parts = std.mem.splitScalar(u8, pattern[1..], '/');
    while (parts.next()) |part| {
        if (part.len == 0) return error.InvalidPattern;
        if (!isParameter(part)) {
            score += 1;
            continue;
        }
        const name = part[1..];
        if (!validName(name) or count == max_params) return error.InvalidPattern;
        for (params[0..count]) |previous| {
            if (std.mem.eql(u8, previous, name)) return error.InvalidPattern;
        }
        params[count] = name;
        count += 1;
    }
    return score;
}

/// True if two valid patterns can match the same path.
pub fn overlaps(a: []const u8, b: []const u8) bool {
    if (a.len == 1 or b.len == 1) return a.len == b.len;
    var left = std.mem.splitScalar(u8, a[1..], '/');
    var right = std.mem.splitScalar(u8, b[1..], '/');
    while (left.next()) |l| {
        const r = right.next() orelse return false;
        if (!isParameter(l) and !isParameter(r) and !std.mem.eql(u8, l, r)) return false;
    }
    return right.next() == null;
}

pub fn match(pattern: []const u8, path: []const u8) ?Params {
    if (pattern.len == 0 or path.len == 0 or pattern[0] != '/' or path[0] != '/') return null;
    if (pattern.len == 1 or path.len == 1) return if (pattern.len == path.len) Params{} else null;
    var pp = std.mem.splitScalar(u8, pattern[1..], '/');
    var actual = std.mem.splitScalar(u8, path[1..], '/');
    var result: Params = .{};
    while (pp.next()) |part| {
        const value = actual.next() orelse return null;
        if (value.len == 0) return null;
        if (isParameter(part)) {
            if (result.len == max_params) return null;
            result.values[result.len] = .{ .name = part[1..], .value = value };
            result.len += 1;
        } else if (!std.mem.eql(u8, part, value)) {
            return null;
        }
    }
    if (actual.next() != null) return null;
    return result;
}

test "strict route pattern validation and matching" {
    try std.testing.expectEqual(@as(usize, 2), try validate("/users/:name/show"));
    try std.testing.expectError(error.InvalidPattern, validate("/users/:id/:id"));
    try std.testing.expectError(error.InvalidPattern, validate("/users//list"));
    try std.testing.expectError(error.InvalidPattern, validate("/users/:"));
    try std.testing.expectError(error.InvalidPattern, validate("/users?q=1"));
    try std.testing.expectEqualStrings("a%2Fb", match("/users/:id", "/users/a%2Fb").?.get("id").?);
    try std.testing.expect(match("/users/:id", "/users/a/b") == null);
    try std.testing.expect(match("/users/:id", "/users/") == null);
    try std.testing.expect(overlaps("/a/:id", "/:name/b"));
    try std.testing.expect(!overlaps("/a/:id", "/b/:id"));
}
