const std = @import("std");
const w = @import("kokow");
const contract = @import("contract");
const mapping = @import("mapping");

fn echo(input: contract.EchoInput) contract.EchoOutput {
    return .{ .message = input.message, .greeting = input.greeting orelse "hello", .nickname = input.nickname };
}

fn mirror(input: contract.EchoInput) contract.EchoOutput {
    return echo(input);
}

const native: contract.EchoService.echo = &echo;

test "koko-api contract generates typed routes and validation" {
    const routes = mapping.routes(.{ echo, mirror });
    const app = try w.App.init(&routes, &.{});
    const cases = [_]struct { wire: []const u8, status: []const u8, body: []const u8 }{
        .{ .wire = "POST /echo HTTP/1.1\r\nHost: localhost\r\nContent-Length: 16\r\n\r\n{\"message\":\"hi\"}", .status = "200 OK", .body = "\"greeting\":\"hello\"" },
        .{ .wire = "POST /echo HTTP/1.1\r\nHost: localhost\r\nContent-Length: 2\r\n\r\n{}", .status = "400 Bad Request", .body = "\"code\":\"missing_field\"" },
        .{ .wire = "POST /echo HTTP/1.1\r\nHost: localhost\r\nContent-Length: 10\r\n\r\n{\"message\"", .status = "400 Bad Request", .body = "\"code\":\"invalid_json\"" },
    };
    for (cases) |case| {
        var reader = std.Io.Reader.fixed(case.wire);
        var writer = std.Io.Writer.Allocating.init(std.testing.allocator);
        defer writer.deinit();
        try w.server.handleOne(app, std.testing.allocator, &reader, &writer.writer, .{});
        const wire = writer.written();
        try std.testing.expect(std.mem.find(u8, wire, case.status) != null);
        try std.testing.expect(std.mem.find(u8, wire, case.body) != null);
    }
}
