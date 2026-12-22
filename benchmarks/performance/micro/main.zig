//! Dependency-free hot-path probes. These are descriptive microbenchmarks, not
//! end-to-end HTTP throughput claims.
const std = @import("std");

fn parseRequestTarget(request: []const u8) ?[]const u8 {
    const first_space = std.mem.indexOfScalar(u8, request, ' ') orelse return null;
    const second_space = std.mem.indexOfScalarPos(u8, request, first_space + 1, ' ') orelse return null;
    return request[first_space + 1 .. second_space];
}

fn headerValue(headers: []const u8, name: []const u8) ?[]const u8 {
    var lines = std.mem.splitSequence(u8, headers, "\r\n");
    while (lines.next()) |line| {
        const colon = std.mem.indexOfScalar(u8, line, ':') orelse continue;
        if (std.ascii.eqlIgnoreCase(std.mem.trim(u8, line[0..colon], " "), name)) {
            return std.mem.trim(u8, line[colon + 1 ..], " ");
        }
    }
    return null;
}

fn routeMatch(path: []const u8) bool {
    return std.mem.startsWith(u8, path, "/users/") and std.mem.endsWith(u8, path, "/items");
}

fn escapeHtml(input: []const u8, output: []u8) usize {
    var written: usize = 0;
    for (input) |byte| {
        const replacement: []const u8 = switch (byte) {
            '&' => "&amp;",
            '<' => "&lt;",
            '>' => "&gt;",
            '"' => "&quot;",
            '\'' => "&#39;",
            else => output[written .. written + 1],
        };
        if (replacement.ptr == output[written .. written + 1].ptr) {
            output[written] = byte;
            written += 1;
        } else {
            @memcpy(output[written .. written + replacement.len], replacement);
            written += replacement.len;
        }
    }
    return written;
}

fn checksum(bytes: []const u8) u64 {
    var value: u64 = 14695981039346656037;
    for (bytes) |byte| {
        value = (value ^ byte) *% 1099511628211;
    }
    return value;
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const iterations = if (args.len > 1) std.fmt.parseInt(u64, args[1], 10) catch 100_000 else 100_000;
    if (iterations == 0) return error.InvalidIterations;
    const request = "GET /users/42/items HTTP/1.1\r\nHost: localhost\r\nX-Token: abc\r\n\r\n";
    const html = "<beta> & \"gamma\"";
    var escaped: [128]u8 = undefined;
    var result: u64 = 0;
    const started = std.Io.Clock.Timestamp.now(init.io, .awake);
    var i: u64 = 0;
    while (i < iterations) : (i += 1) {
        const target = parseRequestTarget(request) orelse return error.InvalidProbe;
        const token = headerValue(request, "x-token") orelse return error.InvalidProbe;
        if (!routeMatch(target)) return error.InvalidProbe;
        const escaped_len = escapeHtml(html, &escaped);
        result +%= checksum(target) ^ checksum(token) ^ checksum(escaped[0..escaped_len]);
    }
    const elapsed_ns: u64 = @intCast(started.durationTo(std.Io.Clock.Timestamp.now(init.io, .awake)).raw.nanoseconds);
    const ns_per_op = @as(f64, @floatFromInt(elapsed_ns)) / @as(f64, @floatFromInt(iterations));
    const ops_per_second = if (ns_per_op > 0) 1_000_000_000.0 / ns_per_op else 0;
    std.debug.print("{{\"iterations\":{d},\"elapsedNs\":{d},\"nsPerOperation\":{d:.3},\"operationsPerSecond\":{d:.3},\"bytesProcessed\":{d},\"allocationsPerOperation\":\"NOT_MEASURED\",\"allocatedBytesPerOperation\":\"NOT_MEASURED\",\"checksum\":{d}}}\n", .{ iterations, elapsed_ns, ns_per_op, ops_per_second, request.len + html.len, result });
}
