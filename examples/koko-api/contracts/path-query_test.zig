const std = @import("std");
const w = @import("kokow");
const contract = @import("contract");
const mapping = @import("mapping");

fn lookup(input: contract.LookupInput) contract.LookupOutput {
    return .{ .value = input.include orelse input.id };
}

fn update(input: contract.UpdateInput) contract.LookupOutput {
    return .{ .value = if (std.mem.eql(u8, input.id, "42")) input.message else "wrong id" };
}

test "IDL generated routes combine path, query, and JSON body" {
    const routes = mapping.routes(.{ lookup, update, lookup });
    const app = try w.App.init(&routes, &.{});
    const cases = [_]struct { wire: []const u8, status: []const u8, body: []const u8 }{
        .{ .wire = "GET /users/42 HTTP/1.1\r\nHost: localhost\r\n\r\n", .status = "200 OK", .body = "\"value\":\"42\"" },
        .{ .wire = "GET /users/42?include=details HTTP/1.1\r\nHost: localhost\r\n\r\n", .status = "200 OK", .body = "\"value\":\"details\"" },
        .{ .wire = "POST /users/42 HTTP/1.1\r\nHost: localhost\r\nContent-Length: 16\r\n\r\n{\"message\":\"hi\"}", .status = "200 OK", .body = "\"value\":\"hi\"" },
        .{ .wire = "POST /users/42 HTTP/1.1\r\nHost: localhost\r\nContent-Length: 29\r\n\r\n{\"message\":\"hi\",\"id\":\"spoof\"}", .status = "400 Bad Request", .body = "\"code\":\"invalid_field\"" },
    };
    for (cases) |case| {
        var reader = std.Io.Reader.fixed(case.wire);
        var writer = std.Io.Writer.Allocating.init(std.testing.allocator);
        defer writer.deinit();
        try w.server.handleOne(app, std.testing.allocator, &reader, &writer.writer, .{});
        try std.testing.expect(std.mem.find(u8, writer.written(), case.status) != null);
        try std.testing.expect(std.mem.find(u8, writer.written(), case.body) != null);
    }
}
