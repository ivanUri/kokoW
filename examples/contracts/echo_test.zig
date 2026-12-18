const std = @import("std");
const w = @import("kokow");
const contract = @import("contract");

fn echo(input: contract.EchoInput) contract.EchoOutput {
    return .{ .message = input.message };
}

// Enforce the signature produced by koko-idl at compile time, rather than
// merely checking that the generated declarations can be imported.
const native: contract.EchoService.echo = &echo;

fn endpoint(ctx: *w.Context) !w.Response {
    const parsed = ctx.request.parseJson(ctx.allocator, contract.EchoInput) catch
        return w.Response.text("Invalid JSON").withStatus(.bad_request);
    defer parsed.deinit();
    const result: contract.EchoOutput = native(parsed.value);
    return w.Response.json(ctx.allocator, result);
}

test "generated contract drives a real HTTP route" {
    const app = try w.App.init(&.{
        .{ .method = .POST, .pattern = "/echo", .operation_id = "echo", .handler = endpoint },
    }, &.{});
    const cases = [_]struct { wire: []const u8, status: []const u8, response: []const u8 }{
        .{ .wire = "POST /echo HTTP/1.1\r\nHost: localhost\r\nContent-Length: 16\r\n\r\n{\"message\":\"hi\"}", .status = "200 OK", .response = "{\"message\":\"hi\"}" },
        .{ .wire = "POST /echo HTTP/1.1\r\nHost: localhost\r\nContent-Length: 2\r\n\r\n{}", .status = "400 Bad Request", .response = "Invalid JSON" },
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
