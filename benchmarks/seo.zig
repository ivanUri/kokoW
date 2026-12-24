//! Native SEO rendering benchmark. It measures the real allocator-backed
//! registry, head, sitemap, and feed code; it is not an HTTP throughput claim.
const std = @import("std");
const seo = @import("kokow").web.seo;

fn checksum(bytes: []const u8) u64 {
    var value: u64 = 14695981039346656037;
    for (bytes) |byte| value = (value ^ byte) *% 1099511628211;
    return value;
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const iterations = if (args.len > 1) std.fmt.parseInt(u64, args[1], 10) catch 1_000 else 1_000;
    if (iterations == 0) return error.InvalidIterations;
    const config: seo.Config = .{ .origin = "https://example.test" };
    const entries = [_]seo.Metadata{
        .{ .path = "/", .title = "Home", .description = "Home page" },
        .{ .path = "/blog/example", .title = "Example", .description = "Example article", .kind = .article, .published_at = "2026-06-30T04:37:58Z", .author = "Koko" },
    };
    const registry = try seo.Registry.init(config, &entries);
    const allocator = init.gpa;
    const started = std.Io.Clock.Timestamp.now(init.io, .awake);
    var bytes: usize = 0;
    var digest: u64 = 0;
    var i: u64 = 0;
    while (i < iterations) : (i += 1) {
        const head = try seo.renderHead(allocator, registry, entries[1], true);
        defer allocator.free(head);
        const sitemap = try seo.sitemap(allocator, registry, true);
        defer allocator.free(sitemap);
        const feed = try seo.feed(allocator, registry);
        defer allocator.free(feed);
        bytes += head.len + sitemap.len + feed.len;
        digest +%= checksum(head) ^ checksum(sitemap) ^ checksum(feed);
    }
    const elapsed_ns: u64 = @intCast(started.durationTo(std.Io.Clock.Timestamp.now(init.io, .awake)).raw.nanoseconds);
    const ns_per_iteration = @as(f64, @floatFromInt(elapsed_ns)) / @as(f64, @floatFromInt(iterations));
    std.debug.print("{{\"iterations\":{d},\"elapsedNs\":{d},\"nsPerIteration\":{d:.3},\"bytesPerIteration\":{d:.3},\"checksum\":{d}}}\n", .{ iterations, elapsed_ns, ns_per_iteration, @as(f64, @floatFromInt(bytes)) / @as(f64, @floatFromInt(iterations)), digest });
}
