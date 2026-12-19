//! Bounded downloads from an explicitly opened regular file. Applications own
//! permission, path selection, file handle lifetime and immutable publication.
const std = @import("std");
const http = @import("../http/root.zig");

pub const Download = struct {
    io: std.Io,
    file: std.Io.File,
    content_type: []const u8 = "application/octet-stream",
    max_bytes: u64,
    attachment: bool = true,

    pub fn respond(self: Download, allocator: std.mem.Allocator, request: http.Request) !http.Response {
        if (request.method != .GET and request.method != .HEAD) return .{
            .status = .method_not_allowed,
            .headers = &.{.{ .name = "allow", .value = "GET, HEAD" }},
        };
        if (self.max_bytes == 0 or self.content_type.len == 0 or !http.isHeaderValue(self.content_type)) return error.InvalidDownloadConfig;
        const stat = try self.file.stat(self.io);
        if (stat.kind != .file) return error.NotRegularFile;
        if (stat.size > self.max_bytes) return error.DownloadSizeLimit;
        var span: Span = .{ .start = 0, .length = stat.size };
        var status: http.Status = .ok;
        var range_value: ?[]const u8 = null;
        // HEAD describes the full representation. If-Range validators are
        // not implemented; conservatively ignore Range when supplied.
        if (request.method == .GET and request.header("if-range") == null) {
            var range: ?[]const u8 = null;
            for (request.headers) |h| {
                if (!std.ascii.eqlIgnoreCase(h.name, "range")) continue;
                if (range != null) return unsatisfiable(allocator, stat.size);
                range = h.value;
            }
            if (range) |value| {
                span = parseRange(value, stat.size) catch return unsatisfiable(allocator, stat.size);
                status = .partial_content;
                range_value = try std.fmt.allocPrint(allocator, "bytes {d}-{d}/{d}", .{ span.start, span.start + span.length - 1, stat.size });
            }
        }
        const headers = try allocator.alloc(http.Header, 3 + @as(usize, @intFromBool(self.attachment)) + @as(usize, @intFromBool(range_value != null)));
        headers[0] = .{ .name = "accept-ranges", .value = "bytes" };
        headers[1] = .{ .name = "cache-control", .value = "no-store" };
        headers[2] = .{ .name = "x-content-type-options", .value = "nosniff" };
        var index: usize = 3;
        if (self.attachment) {
            headers[index] = .{ .name = "content-disposition", .value = "attachment" };
            index += 1;
        }
        if (range_value) |value| headers[index] = .{ .name = "content-range", .value = value };
        var result = http.Response.file(self.content_type, .{ .io = self.io, .handle = self.file, .offset = span.start, .length = span.length }).withStatus(status);
        result.headers = headers;
        return result;
    }
};

const Span = struct { start: u64, length: u64 };

fn number(value: []const u8) !u64 {
    if (value.len == 0) return error.InvalidRange;
    for (value) |c| if (c < '0' or c > '9') return error.InvalidRange;
    return std.fmt.parseInt(u64, value, 10) catch error.InvalidRange;
}

fn parseRange(raw: []const u8, size: u64) !Span {
    if (size == 0 or !std.mem.startsWith(u8, raw, "bytes=")) return error.InvalidRange;
    const value = raw[6..];
    const dash = std.mem.findScalar(u8, value, '-') orelse return error.InvalidRange;
    if (dash == 0) {
        const suffix = try number(value[1..]);
        if (suffix == 0) return error.InvalidRange;
        const length = @min(suffix, size);
        return .{ .start = size - length, .length = length };
    }
    const start = try number(value[0..dash]);
    if (start >= size) return error.InvalidRange;
    const end = if (dash + 1 == value.len) size - 1 else @min(try number(value[dash + 1 ..]), size - 1);
    if (end < start) return error.InvalidRange;
    return .{ .start = start, .length = end - start + 1 };
}

fn unsatisfiable(allocator: std.mem.Allocator, size: u64) !http.Response {
    const header = try allocator.alloc(http.Header, 1);
    errdefer allocator.free(header);
    header[0] = .{ .name = "content-range", .value = try std.fmt.allocPrint(allocator, "bytes */{d}", .{size}) };
    return .{ .status = .range_not_satisfiable, .body = "Invalid or unsupported range", .headers = header };
}

test "single byte ranges are bounded and overflow safe" {
    try std.testing.expectEqual(Span{ .start = 2, .length = 3 }, try parseRange("bytes=2-4", 10));
    try std.testing.expectEqual(Span{ .start = 7, .length = 3 }, try parseRange("bytes=-3", 10));
    try std.testing.expectEqual(Span{ .start = 8, .length = 2 }, try parseRange("bytes=8-", 10));
    try std.testing.expectError(error.InvalidRange, parseRange("bytes=0-1,3-4", 10));
    try std.testing.expectError(error.InvalidRange, parseRange("bytes=18446744073709551616-", 10));
    try std.testing.expectError(error.InvalidRange, parseRange("bytes=-0", 10));
}
