const std = @import("std");
const w = @import("kokow");
const contract = @import("contract");
const mapping = @import("mapping");

fn echo(input: contract.EchoInput) contract.EchoOutput {
    return .{
        .message = input.message,
        .greeting = input.greeting orelse "hello",
        .nickname = input.nickname,
    };
}

fn mirror(input: contract.EchoInput) contract.EchoOutput {
    return echo(input);
}

// Enforce the signature produced by koko-idl at compile time, rather than
// merely checking that the generated declarations can be imported.
const native: contract.EchoService.echo = &echo;

test "generated contract drives a real HTTP route" {
    const routes = mapping.routes(.{ echo, mirror });
    const app = try w.App.init(&routes, &.{});
    const cases = [_]struct { wire: []const u8, status: []const u8, response: []const u8 }{
        .{ .wire = "POST /echo HTTP/1.1\r\nHost: localhost\r\nContent-Length: 16\r\n\r\n{\"message\":\"hi\"}", .status = "200 OK", .response = "\"greeting\":\"hello\"" },
        .{ .wire = "POST /echo HTTP/1.1\r\nHost: localhost\r\nContent-Length: 2\r\n\r\n{}", .status = "400 Bad Request", .response = "\"code\":\"missing_field\"" },
        .{ .wire = "POST /echo HTTP/1.1\r\nHost: localhost\r\nContent-Length: 13\r\n\r\n{\"message\":1}", .status = "400 Bad Request", .response = "\"code\":\"invalid_field\"" },
        .{ .wire = "POST /echo HTTP/1.1\r\nHost: localhost\r\nContent-Length: 29\r\n\r\n{\"message\":\"hi\",\"extra\":true}", .status = "400 Bad Request", .response = "\"code\":\"unknown_field\"" },
        .{ .wire = "POST /echo HTTP/1.1\r\nHost: localhost\r\nContent-Length: 10\r\n\r\n{\"message\"", .status = "400 Bad Request", .response = "\"code\":\"invalid_json\"" },
        .{ .wire = "POST /mirror HTTP/1.1\r\nHost: localhost\r\nContent-Length: 16\r\n\r\n{\"message\":\"hi\"}", .status = "200 OK", .response = "\"message\":\"hi\"" },
    };
    for (cases) |case| {
        var reader = std.Io.Reader.fixed(case.wire);
        var writer = std.Io.Writer.Allocating.init(std.testing.allocator);
        defer writer.deinit();
        try w.server.handleOne(app, std.testing.allocator, &reader, &writer.writer, .{});
        const wire = writer.written();
        try std.testing.expect(std.mem.find(u8, wire, case.status) != null);
        try std.testing.expect(std.mem.find(u8, wire, case.response) != null);
    }
}
