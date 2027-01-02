//! Strict, bounded HTTP/1 request body readers.
//!
//! The standard library readers panic on some hostile input (an oversized chunk
//! size, a HEAD request with framing headers) and accept non-hex chunk sizes, so
//! request bodies are decoded here. Memory grows with the bytes that actually
//! arrive, never with what the peer merely announces. The caller owns the
//! returned list and releases it with the same allocator.
const std = @import("std");

pub const Error = error{ InvalidChunk, BodyTooLarge, ReadFailed, EndOfStream, OutOfMemory };

/// Most memory reserved ahead of the bytes received.
const step = 16 * 1024;
const max_size_line = 1024;
const max_trailer_bytes = 8 * 1024;

fn appendExact(in: *std.Io.Reader, allocator: std.mem.Allocator, body: *std.ArrayList(u8), length: usize) Error!void {
    var remaining = length;
    while (remaining != 0) {
        const wanted = @min(remaining, step);
        try body.ensureUnusedCapacity(allocator, wanted);
        try in.readSliceAll(body.unusedCapacitySlice()[0..wanted]);
        body.items.len += wanted;
        remaining -= wanted;
    }
}

/// Reads a `Content-Length` body. The caller has already bounded `length`.
pub fn readLength(in: *std.Io.Reader, allocator: std.mem.Allocator, length: usize) Error!std.ArrayList(u8) {
    var body: std.ArrayList(u8) = .empty;
    errdefer body.deinit(allocator);
    try appendExact(in, allocator, &body, length);
    return body;
}

/// Returns one CRLF-terminated line without its terminator.
fn line(in: *std.Io.Reader) Error![]const u8 {
    const bytes = in.takeDelimiterInclusive('\n') catch |err| switch (err) {
        error.StreamTooLong => return error.InvalidChunk,
        error.ReadFailed => return error.ReadFailed,
        error.EndOfStream => return error.EndOfStream,
    };
    if (bytes.len < 2 or bytes[bytes.len - 2] != '\r') return error.InvalidChunk;
    const content = bytes[0 .. bytes.len - 2];
    for (content) |byte| if ((byte < 32 and byte != '\t') or byte == 127) return error.InvalidChunk;
    return content;
}

fn chunkSize(text: []const u8) Error!u64 {
    if (text.len > max_size_line) return error.InvalidChunk;
    const digits = text[0 .. std.mem.findScalar(u8, text, ';') orelse text.len];
    if (digits.len == 0 or digits.len > 16) return error.InvalidChunk;
    for (digits) |byte| if (!std.ascii.isHex(byte)) return error.InvalidChunk;
    return std.fmt.parseInt(u64, digits, 16) catch error.InvalidChunk;
}

/// Decodes a chunked body of at most `max_bytes`, consuming its trailers.
pub fn readChunked(in: *std.Io.Reader, allocator: std.mem.Allocator, max_bytes: usize) Error!std.ArrayList(u8) {
    var body: std.ArrayList(u8) = .empty;
    errdefer body.deinit(allocator);
    while (true) {
        const size = try chunkSize(try line(in));
        if (size == 0) break;
        if (size > max_bytes - body.items.len) return error.BodyTooLarge;
        try appendExact(in, allocator, &body, @intCast(size));
        if ((try line(in)).len != 0) return error.InvalidChunk;
    }
    var trailer_bytes: usize = 0;
    while (true) {
        const trailer = try line(in);
        if (trailer.len == 0) return body;
        trailer_bytes += trailer.len;
        if (trailer_bytes > max_trailer_bytes) return error.InvalidChunk;
    }
}

fn expectChunked(input: []const u8, expected: []const u8) !void {
    var in = std.Io.Reader.fixed(input);
    var body = try readChunked(&in, std.testing.allocator, 64);
    defer body.deinit(std.testing.allocator);
    try std.testing.expectEqualStrings(expected, body.items);
}

fn expectRejected(input: []const u8, expected: Error) !void {
    var in = std.Io.Reader.fixed(input);
    try std.testing.expectError(expected, readChunked(&in, std.testing.allocator, 64));
}

test "chunked body decodes sizes, extensions and trailers" {
    try expectChunked("3\r\nabc\r\nA;name=v\r\n0123456789\r\n0\r\nx-trailer: 1\r\n\r\n", "abc0123456789");
    try expectChunked("0\r\n\r\n", "");
}

test "chunked body rejects hostile framing without overflowing" {
    try expectRejected("ffffffffffffffff\r\nAAAA", error.BodyTooLarge);
    try expectRejected("1ffffffffffffffff\r\n", error.InvalidChunk);
    try expectRejected("g\r\n0123456789abcdef\r\n0\r\n\r\n", error.InvalidChunk);
    try expectRejected("+1\r\na\r\n0\r\n\r\n", error.InvalidChunk);
    try expectRejected("1\na\n0\n\n", error.InvalidChunk);
    try expectRejected("1\r\nab\r\n0\r\n\r\n", error.InvalidChunk);
    try expectRejected("41\r\n", error.BodyTooLarge);
    try expectRejected("3\r\nab", error.EndOfStream);
}

test "content-length body stops at the declared length" {
    var in = std.Io.Reader.fixed("hello world");
    var body = try readLength(&in, std.testing.allocator, 5);
    defer body.deinit(std.testing.allocator);
    try std.testing.expectEqualStrings("hello", body.items);
    try std.testing.expectError(error.EndOfStream, readLength(&in, std.testing.allocator, 50));
}
