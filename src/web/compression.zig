//! Gzip for dynamic responses. Add `middleware` with `app.use`.
//!
//! Do not enable it for responses that mix a secret with text an attacker
//! controls: compressed length can reveal the secret (BREACH).
const std = @import("std");
const http = @import("../http/root.zig");
const context = @import("../middleware/context.zig");
const chain = @import("../middleware/chain.zig");

/// Smaller bodies cost more to compress than they save.
const min_bytes = 1024;
const sample = blk: {
    @setEvalBranchQuota(10_000);
    var text: [2400]u8 = undefined;
    for (&text, 0..) |*byte, i| byte.* = "kokow "[i % 6];
    break :blk text;
};
const max_bytes = 4 * 1024 * 1024;

fn acceptsGzip(header: []const u8) bool {
    var items = std.mem.splitScalar(u8, header, ',');
    while (items.next()) |item| {
        var parts = std.mem.splitScalar(u8, item, ';');
        if (!std.ascii.eqlIgnoreCase(std.mem.trim(u8, parts.first(), " \t"), "gzip")) continue;
        const parameter = std.mem.trim(u8, parts.rest(), " \t");
        return !(std.mem.eql(u8, parameter, "q=0") or std.mem.eql(u8, parameter, "q=0.0"));
    }
    return false;
}

fn compressible(content_type: []const u8) bool {
    return std.mem.startsWith(u8, content_type, "text/") and !std.mem.startsWith(u8, content_type, "text/event-stream") or
        std.mem.startsWith(u8, content_type, "application/json") or
        std.mem.startsWith(u8, content_type, "application/javascript") or
        std.mem.startsWith(u8, content_type, "image/svg+xml");
}

fn gzip(allocator: std.mem.Allocator, bytes: []const u8) ![]u8 {
    var out = try std.Io.Writer.Allocating.initCapacity(allocator, bytes.len / 2 + 64);
    errdefer out.deinit();
    const window = try allocator.alloc(u8, std.compress.flate.max_window_len);
    defer allocator.free(window);
    const compressor = try allocator.create(std.compress.flate.Compress);
    defer allocator.destroy(compressor);
    compressor.* = try .init(&out.writer, window, .gzip, .fastest);
    try compressor.writer.writeAll(bytes);
    try compressor.finish();
    return out.toOwnedSlice();
}

/// Everything allocated here comes from the request allocator.
pub fn middleware(ctx: *context.Context, next: chain.Next) anyerror!http.Response {
    var response = try next.run(ctx);
    if (response.stream != null or response.file_body != null or response.websocket_upgrade != null) return response;
    if (response.body.len < min_bytes or response.body.len > max_bytes or !compressible(response.content_type)) return response;
    for (response.headers) |header| if (std.ascii.eqlIgnoreCase(header.name, "content-encoding")) return response;

    const encoded = acceptsGzip(ctx.request.header("accept-encoding") orelse "");
    const extra: usize = if (encoded) 2 else 1;
    const headers = try ctx.allocator.alloc(http.Header, response.headers.len + extra);
    @memcpy(headers[0..response.headers.len], response.headers);
    // Caches must key on the request header even for the identity answer.
    headers[response.headers.len] = .{ .name = "vary", .value = "Accept-Encoding" };
    if (encoded) {
        headers[response.headers.len + 1] = .{ .name = "content-encoding", .value = "gzip" };
        response.body = try gzip(ctx.allocator, response.body);
    }
    response.headers = headers;
    return response;
}

test "large text is gzipped only for clients that accept it" {
    const handler = struct {
        fn run(_: *context.Context) !http.Response {
            return http.Response.text(&sample);
        }
    }.run;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var ctx: context.Context = .{ .allocator = arena.allocator(), .request = try http.Request.init(.GET, "/", &.{.{ .name = "accept-encoding", .value = "br, gzip" }}, "") };
    const next: chain.Next = .{ .middleware = &.{}, .handler = handler };
    const packed_response = try middleware(&ctx, next);
    try std.testing.expect(packed_response.body.len < 200);
    var input = std.Io.Reader.fixed(packed_response.body);
    var window: [std.compress.flate.max_window_len]u8 = undefined;
    var decompress = std.compress.flate.Decompress.init(&input, .gzip, &window);
    const plain = try decompress.reader.allocRemaining(arena.allocator(), .unlimited);
    try std.testing.expectEqualStrings(&sample, plain);

    ctx.request = try http.Request.init(.GET, "/", &.{.{ .name = "accept-encoding", .value = "gzip;q=0" }}, "");
    try std.testing.expectEqual(2400, (try middleware(&ctx, next)).body.len);
}
