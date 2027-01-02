//! Loopback throughput and latency of the server itself: one JSON route, many
//! keep-alive connections, client and server on the same machine. Compare runs
//! of KokoW against each other; the numbers are not a capacity claim.
const std = @import("std");
const w = @import("kokow");

const request = "GET /users/42 HTTP/1.1\r\nHost: localhost\r\n\r\n";
const connections = 64;
const requests_per_connection = 2000;

fn user(ctx: *w.Context) !w.Response {
    return ctx.json(.{ .id = try ctx.paramAs(u32, "id"), .name = "Ada" });
}

const Client = struct {
    io: std.Io,
    address: std.Io.net.IpAddress,
    latencies: []u64,
    failed: bool = false,

    fn run(self: *Client) void {
        self.exchange() catch {
            self.failed = true;
        };
    }

    fn exchange(self: *Client) !void {
        const stream = try self.address.connect(self.io, .{ .mode = .stream });
        defer stream.close(self.io);
        var read_buffer: [4096]u8 = undefined;
        var write_buffer: [256]u8 = undefined;
        var reader = stream.reader(self.io, &read_buffer);
        var writer = stream.writer(self.io, &write_buffer);
        for (self.latencies) |*latency| {
            const started = std.Io.Timestamp.now(self.io, .awake);
            try writer.interface.writeAll(request);
            try writer.interface.flush();
            var length: usize = 0;
            var line = try reader.interface.takeDelimiterInclusive('\n');
            if (!std.mem.startsWith(u8, line, "HTTP/1.1 200")) return error.UnexpectedStatus;
            while (line.len > 2) {
                line = try reader.interface.takeDelimiterInclusive('\n');
                if (std.ascii.startsWithIgnoreCase(line, "content-length:"))
                    length = try std.fmt.parseInt(usize, std.mem.trim(u8, line["content-length:".len..], " \r\n"), 10);
            }
            try reader.interface.discardAll(length);
            latency.* = @intCast(started.durationTo(std.Io.Timestamp.now(self.io, .awake)).nanoseconds);
        }
    }
};

fn serve(io: std.Io, allocator: std.mem.Allocator, app: w.App, controller: *w.server.ShutdownController) void {
    w.server.serveWithShutdown(io, allocator, .{ .ip4 = .loopback(0) }, app, .{
        .max_requests_per_connection = null,
        .connection_threads = connections,
    }, controller) catch |err| std.debug.panic("server failed: {s}", .{@errorName(err)});
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const allocator = init.gpa;
    var app = try w.Application.init(init.arena.allocator());
    defer app.deinit();
    try app.get("/users/:id", user);
    var runtime = try app.build();
    defer runtime.deinit() catch {};

    var controller = w.server.ShutdownController.init(io);
    const server_thread = try std.Thread.spawn(.{}, serve, .{ io, allocator, runtime.app, &controller });
    defer {
        controller.request();
        server_thread.join();
    }
    const address = while (true) {
        if (controller.boundAddress()) |bound| break bound;
        try std.Io.sleep(io, .fromMilliseconds(1), .awake);
    };

    const latencies = try allocator.alloc(u64, connections * requests_per_connection);
    defer allocator.free(latencies);
    var clients: [connections]Client = undefined;
    var threads: [connections]std.Thread = undefined;
    const started = std.Io.Timestamp.now(io, .awake);
    for (&clients, &threads, 0..) |*client, *thread, index| {
        client.* = .{ .io = io, .address = address, .latencies = latencies[index * requests_per_connection ..][0..requests_per_connection] };
        thread.* = try std.Thread.spawn(.{}, Client.run, .{client});
    }
    for (&threads) |thread| thread.join();
    const elapsed = started.durationTo(std.Io.Timestamp.now(io, .awake)).nanoseconds;
    for (&clients) |client| if (client.failed) return error.ClientFailed;

    std.mem.sort(u64, latencies, {}, std.sort.asc(u64));
    const seconds = @as(f64, @floatFromInt(elapsed)) / std.time.ns_per_s;
    std.log.info("{d} requests on {d} connections in {d:.2}s = {d:.0} req/s", .{ latencies.len, connections, seconds, @as(f64, @floatFromInt(latencies.len)) / seconds });
    std.log.info("latency p50 {d} us, p99 {d} us, max {d} us", .{
        latencies[latencies.len / 2] / 1000,
        latencies[latencies.len * 99 / 100] / 1000,
        latencies[latencies.len - 1] / 1000,
    });
}
