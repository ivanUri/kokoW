//! Bounded, borrowed multipart/form-data parser for already bounded request
//! bodies. No filesystem writes, implicit filename decoding or nested MIME.
//! Caller owns output slots and treats all returned names/data as untrusted.
const std = @import("std");
const headers = @import("headers.zig");
const Request = @import("request.zig").Request;

pub const Part = struct {
    name: []const u8,
    filename: ?[]const u8,
    content_type: ?[]const u8,
    data: []const u8,
};

pub const Limits = struct {
    max_part_bytes: usize = 1024 * 1024,
    max_header_bytes: usize = 4096,
    max_headers: usize = 16,
};

const Param = struct { name: []const u8, value: []const u8 };

/// Strict MIME parameter parsing. Quoted semicolons are supported; quoted
/// escape sequences are intentionally rejected rather than mis-decoded.
fn nextParam(rest: *[]const u8) !?Param {
    rest.* = std.mem.trimStart(u8, rest.*, " \t");
    if (rest.*.len == 0) return null;
    if (rest.*[0] != ';') return error.InvalidParameter;
    rest.* = std.mem.trimStart(u8, rest.*[1..], " \t");
    const eq = std.mem.findScalar(u8, rest.*, '=') orelse return error.InvalidParameter;
    const name = std.mem.trimEnd(u8, rest.*[0..eq], " \t");
    if (!headers.isToken(name)) return error.InvalidParameter;
    rest.* = std.mem.trimStart(u8, rest.*[eq + 1 ..], " \t");
    if (rest.*.len == 0) return error.InvalidParameter;
    if (rest.*[0] == '"') {
        const end = (std.mem.findScalar(u8, rest.*[1..], '"') orelse return error.InvalidParameter) + 1;
        const value = rest.*[1..end];
        if (std.mem.findScalar(u8, value, '\\') != null or !headers.isHeaderValue(value)) return error.InvalidParameter;
        rest.* = rest.*[end + 1 ..];
        return .{ .name = name, .value = value };
    }
    const end = std.mem.findScalar(u8, rest.*, ';') orelse rest.*.len;
    const value = std.mem.trimEnd(u8, rest.*[0..end], " \t");
    if (!headers.isToken(value)) return error.InvalidParameter;
    rest.* = rest.*[end..];
    return .{ .name = name, .value = value };
}

fn mediaType(value: []const u8, expected: []const u8) ![]const u8 {
    const end = std.mem.findScalar(u8, value, ';') orelse value.len;
    if (!std.ascii.eqlIgnoreCase(std.mem.trim(u8, value[0..end], " \t"), expected)) return error.InvalidMediaType;
    return value[end..];
}

fn boundaryFrom(content_type: []const u8) ![]const u8 {
    var rest = try mediaType(content_type, "multipart/form-data");
    var result: ?[]const u8 = null;
    while (try nextParam(&rest)) |param| {
        if (!std.ascii.eqlIgnoreCase(param.name, "boundary")) continue;
        if (result != null) return error.InvalidBoundary;
        result = param.value;
    }
    const boundary = result orelse return error.InvalidBoundary;
    if (boundary.len == 0 or boundary.len > 70 or boundary[boundary.len - 1] == ' ') return error.InvalidBoundary;
    for (boundary) |c| switch (c) {
        'a'...'z', 'A'...'Z', '0'...'9', '\'', '(', ')', '+', '_', ',', '-', '.', '/', ':', '=', '?', ' ' => {},
        else => return error.InvalidBoundary,
    };
    return boundary;
}

fn disposition(value: []const u8, part: *Part) !void {
    var rest = try mediaType(value, "form-data");
    var found_name = false;
    while (try nextParam(&rest)) |param| {
        if (std.ascii.eqlIgnoreCase(param.name, "name")) {
            if (found_name or param.value.len == 0) return error.InvalidDisposition;
            part.name = param.value;
            found_name = true;
        } else if (std.ascii.eqlIgnoreCase(param.name, "filename")) {
            if (part.filename != null) return error.InvalidDisposition;
            part.filename = param.value;
        } else if (std.ascii.eqlIgnoreCase(param.name, "filename*")) return error.UnsupportedFilenameEncoding;
    }
    if (!found_name) return error.InvalidDisposition;
}

fn parseHeaders(bytes: []const u8, limits: Limits) !Part {
    var result = Part{ .name = "", .filename = null, .content_type = null, .data = "" };
    var lines = std.mem.splitSequence(u8, bytes, "\r\n");
    var count: usize = 0;
    var found_disposition = false;
    while (lines.next()) |line| {
        count += 1;
        if (count > limits.max_headers) return error.HeaderLimit;
        const colon = std.mem.findScalar(u8, line, ':') orelse return error.InvalidPartHeader;
        const name = line[0..colon];
        const value = std.mem.trim(u8, line[colon + 1 ..], " \t");
        if (!headers.isToken(name) or !headers.isHeaderValue(value)) return error.InvalidPartHeader;
        if (std.ascii.eqlIgnoreCase(name, "content-disposition")) {
            if (found_disposition) return error.InvalidDisposition;
            found_disposition = true;
            try disposition(value, &result);
        } else if (std.ascii.eqlIgnoreCase(name, "content-type")) {
            if (result.content_type != null or value.len == 0) return error.InvalidPartHeader;
            // Nested MIME is not silently parsed as an ordinary part.
            if (value.len >= 10 and std.ascii.eqlIgnoreCase(value[0..10], "multipart/")) return error.UnsupportedNestedMultipart;
            result.content_type = value;
        } else if (std.ascii.eqlIgnoreCase(name, "content-transfer-encoding")) return error.UnsupportedTransferEncoding;
    }
    if (!found_disposition) return error.InvalidDisposition;
    return result;
}

/// Parse a complete browser-style multipart body (no preamble/epilogue).
/// Returns a borrowed slice of caller's slots. On error no result is exposed;
/// callers must ignore partially filled slots. Body limit remains transport-owned.
pub fn parse(request: Request, output: []Part, limits: Limits) ![]Part {
    var content_type: ?[]const u8 = null;
    for (request.headers) |h| if (std.ascii.eqlIgnoreCase(h.name, "content-type")) {
        if (content_type != null) return error.DuplicateContentType;
        content_type = h.value;
    };
    const boundary = try boundaryFrom(content_type orelse return error.MissingContentType);
    var delimiter_buffer: [74]u8 = undefined;
    const delimiter = try std.fmt.bufPrint(&delimiter_buffer, "\r\n--{s}", .{boundary});
    var remaining = request.body;
    if (!std.mem.startsWith(u8, remaining, delimiter[2..])) return error.InvalidBoundary;
    remaining = remaining[delimiter.len - 2 ..];
    var count: usize = 0;
    while (true) {
        if (std.mem.startsWith(u8, remaining, "--")) {
            if (remaining.len != 2 and !std.mem.eql(u8, remaining, "--\r\n")) return error.InvalidBoundary;
            return output[0..count];
        }
        if (!std.mem.startsWith(u8, remaining, "\r\n")) return error.InvalidBoundary;
        remaining = remaining[2..];
        if (count == output.len) return error.PartLimit;
        const head_end = std.mem.find(u8, remaining[0..@min(remaining.len, limits.max_header_bytes +| 4)], "\r\n\r\n") orelse return error.HeaderLimit;
        var part = try parseHeaders(remaining[0..head_end], limits);
        remaining = remaining[head_end + 4 ..];
        // False delimiter prefixes inside binary data are preserved. The
        // suffix must be CRLF or a closing marker followed by CRLF/end.
        var search: usize = 0;
        const data_end = while (std.mem.findPos(u8, remaining, search, delimiter)) |pos| {
            if (pos > limits.max_part_bytes) return error.PartSizeLimit;
            const tail = remaining[pos + delimiter.len ..];
            if (std.mem.startsWith(u8, tail, "\r\n") or std.mem.eql(u8, tail, "--") or std.mem.startsWith(u8, tail, "--\r\n")) break pos;
            search = pos + 1;
        } else return if (remaining.len > limits.max_part_bytes) error.PartSizeLimit else error.MissingClosingBoundary;
        part.data = remaining[0..data_end];
        output[count] = part;
        count += 1;
        remaining = remaining[data_end + delimiter.len ..];
    }
}

test "multipart preserves binary bytes, repeated field names and false boundary prefixes" {
    const raw = "--z\r\nContent-Disposition: form-data; name=\"tag\"\r\n\r\none\r\n--z\r\nContent-Disposition: form-data; name=\"tag\"; filename=\"a;b.bin\"\r\nContent-Type: application/octet-stream\r\n\r\n\x00\xff\r\n--zX\r\n--z--\r\n";
    const request = try Request.init(.POST, "/upload", &.{.{ .name = "content-type", .value = "multipart/form-data; boundary=\"z\"" }}, raw);
    var slots: [2]Part = undefined;
    const parts = try parse(request, &slots, .{});
    try std.testing.expectEqual(@as(usize, 2), parts.len);
    try std.testing.expectEqualStrings("tag", parts[1].name);
    try std.testing.expectEqualStrings("a;b.bin", parts[1].filename.?);
    try std.testing.expectEqualStrings("\x00\xff\r\n--zX", parts[1].data);
    try std.testing.expectError(error.PartLimit, parse(request, slots[0..1], .{}));
    try std.testing.expectError(error.PartSizeLimit, parse(request, &slots, .{ .max_part_bytes = 2 }));
    try std.testing.expectError(error.HeaderLimit, parse(request, &slots, .{ .max_header_bytes = 4 }));
}

test "multipart rejects missing final boundary and duplicate disposition fields" {
    var slots: [1]Part = undefined;
    const ct: []const headers.Header = &.{.{ .name = "content-type", .value = "multipart/form-data; boundary=z" }};
    try std.testing.expectError(error.MissingClosingBoundary, parse(try Request.init(.POST, "/", ct, "--z\r\nContent-Disposition: form-data; name=a\r\n\r\nvalue"), &slots, .{}));
    try std.testing.expectError(error.InvalidDisposition, parse(try Request.init(.POST, "/", ct, "--z\r\nContent-Disposition: form-data; name=a; name=b\r\n\r\nvalue\r\n--z--"), &slots, .{}));
    try std.testing.expectError(error.InvalidBoundary, parse(try Request.init(.POST, "/", &.{.{ .name = "content-type", .value = "multipart/form-data; boundary=z; boundary=y" }}, ""), &slots, .{}));
}

test "multipart hostile headers never become file paths or implicit decoded data" {
    var slots: [1]Part = undefined;
    const ct: []const headers.Header = &.{.{ .name = "content-type", .value = "multipart/form-data; boundary=z" }};
    const request = try Request.init(.POST, "/", ct, "--z\r\nContent-Disposition: form-data; name=file; filename=\"../../private.txt\"\r\n\r\nabc\r\n--z--");
    const parts = try parse(request, &slots, .{ .max_part_bytes = 3 });
    try std.testing.expectEqualStrings("../../private.txt", parts[0].filename.?);
    try std.testing.expectEqualStrings("abc", parts[0].data);
    try std.testing.expectError(error.InvalidDisposition, parse(try Request.init(.POST, "/", ct, "--z\r\nContent-Disposition: form-data; name=a\r\nContent-Disposition: form-data; name=b\r\n\r\n\r\n--z--"), &slots, .{}));
    try std.testing.expectError(error.UnsupportedTransferEncoding, parse(try Request.init(.POST, "/", ct, "--z\r\nContent-Disposition: form-data; name=a\r\nContent-Transfer-Encoding: base64\r\n\r\nYWJj\r\n--z--"), &slots, .{}));
    try std.testing.expectError(error.UnsupportedNestedMultipart, parse(try Request.init(.POST, "/", ct, "--z\r\nContent-Disposition: form-data; name=a\r\nContent-Type: multipart/mixed\r\n\r\nabc\r\n--z--"), &slots, .{}));
    try std.testing.expectError(error.DuplicateContentType, parse(try Request.init(.POST, "/", &.{ ct[0], ct[0] }, request.body), &slots, .{}));
}

test "truncated multipart input has no successful partial form" {
    const raw = "--z\r\nContent-Disposition: form-data; name=a\r\n\r\nabc\r\n--z--";
    const ct: []const headers.Header = &.{.{ .name = "content-type", .value = "multipart/form-data; boundary=z" }};
    var slots: [1]Part = undefined;
    for (0..raw.len) |end| {
        const request = try Request.init(.POST, "/", ct, raw[0..end]);
        if (parse(request, &slots, .{})) |_| return error.AcceptedTruncation else |_| {}
    }
    try std.testing.expectEqual(@as(usize, 1), (try parse(try Request.init(.POST, "/", ct, raw), &slots, .{})).len);
}
