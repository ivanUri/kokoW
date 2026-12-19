//! Web-facing metadata that stays independent from the HTTP transport.
const std = @import("std");

pub const Asset = struct {
    path: []const u8,
    content_type: []const u8,

    pub fn validate(self: Asset) !void {
        if (self.path.len == 0 or self.path[0] != '/') return error.InvalidAssetPath;
        if (self.content_type.len == 0) return error.MissingContentType;
    }
};

test "web asset metadata has a stable boundary" {
    try (Asset{ .path = "/app.js", .content_type = "text/javascript" }).validate();
    try std.testing.expectError(error.InvalidAssetPath, (Asset{ .path = "app.js", .content_type = "text/javascript" }).validate());
}

const http = @import("../http/root.zig");
const context = @import("../middleware/context.zig");
const chain = @import("../middleware/chain.zig");

pub const Cache = enum {
    no_store,
    revalidate,
    // Use only for immutable, versioned URLs.
    immutable,

    fn value(self: Cache) []const u8 {
        return switch (self) {
            .no_store => "no-store",
            .revalidate => "public, max-age=0, must-revalidate",
            .immutable => "public, max-age=31536000, immutable",
        };
    }
};

pub const File = struct {
    path: []const u8,
    content_type: []const u8,
    bytes: []const u8,
    cache: Cache = .no_store,
};

/// Public files explicitly registered by the application. No path is ever
/// mapped onto the filesystem, so encoded separators, symlinks and traversal
/// cannot expose a directory or another file.
pub const Bundle = struct {
    files: []const File,

    pub fn init(files: []const File) !Bundle {
        for (files, 0..) |file, i| {
            try (Asset{ .path = file.path, .content_type = file.content_type }).validate();
            if (file.path.len > http.max_target_bytes or !http.isHeaderValue(file.content_type)) return error.InvalidAsset;
            if (!canonicalPath(file.path)) return error.InvalidAssetPath;
            for (files[0..i]) |previous| if (std.mem.eql(u8, previous.path, file.path)) return error.DuplicateAsset;
        }
        return .{ .files = files };
    }

    /// Borrows bytes from the bundle; header allocations use the request arena.
    pub fn respond(self: Bundle, allocator: std.mem.Allocator, request: http.Request) !http.Response {
        if (request.method != .GET and request.method != .HEAD) return .{
            .status = .method_not_allowed,
            .headers = &.{.{ .name = "allow", .value = "GET, HEAD" }},
        };
        if (!canonicalPath(request.path)) return http.Response.text("Not found").withStatus(.not_found);
        for (self.files) |file| {
            if (!std.mem.eql(u8, file.path, request.path)) continue;
            const headers = try allocator.alloc(http.Header, if (file.cache == .no_store) 2 else 3);
            errdefer allocator.free(headers);
            headers[0] = .{ .name = "cache-control", .value = file.cache.value() };
            headers[1] = .{ .name = "x-content-type-options", .value = "nosniff" };
            if (file.cache != .no_store) {
                var hash: [32]u8 = undefined;
                std.crypto.hash.sha2.Sha256.hash(file.bytes, &hash, .{});
                const hex = std.fmt.bytesToHex(hash, .lower);
                const tag = try std.fmt.allocPrint(allocator, "\"{s}\"", .{&hex});
                headers[2] = .{ .name = "etag", .value = tag };
                if (matches(request, tag)) return .{ .status = .not_modified, .content_type = file.content_type, .headers = headers };
            }
            return .{ .content_type = file.content_type, .body = file.bytes, .headers = headers };
        }
        return http.Response.text("Not found").withStatus(.not_found);
    }
};

fn canonicalPath(path: []const u8) bool {
    if (path.len == 0 or path[0] != '/') return false;
    if (std.mem.eql(u8, path, "/")) return true;
    var segments = std.mem.splitScalar(u8, path[1..], '/');
    while (segments.next()) |segment| {
        if (segment.len == 0 or std.mem.eql(u8, segment, ".") or std.mem.eql(u8, segment, "..")) return false;
        for (segment) |c| switch (c) {
            'a'...'z', 'A'...'Z', '0'...'9', '-', '.', '_', '~' => {},
            else => return false,
        };
    }
    return true;
}

fn matches(request: http.Request, tag: []const u8) bool {
    for (request.headers) |header| {
        if (!std.ascii.eqlIgnoreCase(header.name, "if-none-match")) continue;
        // ETags can contain commas in their opaque value. Scan quoted tokens
        // instead of splitting inside them. Ignore malformed header fields.
        var remaining = std.mem.trim(u8, header.value, " \t");
        if (std.mem.eql(u8, remaining, "*")) return true;
        var found = false;
        while (remaining.len != 0) {
            if (std.mem.startsWith(u8, remaining, "W/")) remaining = remaining[2..];
            if (remaining.len == 0 or remaining[0] != '"') break;
            const end = (std.mem.findScalar(u8, remaining[1..], '"') orelse break) + 2;
            if (std.mem.eql(u8, remaining[0..end], tag)) found = true;
            remaining = std.mem.trimStart(u8, remaining[end..], " \t");
            if (remaining.len == 0) {
                if (found) return true;
                break;
            }
            if (remaining[0] != ',') break;
            remaining = std.mem.trimStart(u8, remaining[1..], " \t");
        }
    }
    return false;
}

/// Compile-time validated handler for explicit routes or a wildcard mount.
/// The file paths are absolute request paths, not relative disk paths.
pub fn handler(comptime files: []const File) chain.Handler {
    const bundle = comptime Bundle.init(files) catch @compileError("invalid static asset manifest");
    return struct {
        fn serve(ctx: *context.Context) !http.Response {
            return bundle.respond(ctx.allocator, ctx.request);
        }
    }.serve;
}

test "asset bundle rejects traversal, duplicates and header injection" {
    const file = File{ .path = "/a.txt", .content_type = "text/plain", .bytes = "a" };
    try std.testing.expectError(error.DuplicateAsset, Bundle.init(&.{ file, file }));
    try std.testing.expectError(error.InvalidAssetPath, Bundle.init(&.{.{ .path = "/a/../b", .content_type = "text/plain", .bytes = "b" }}));
    try std.testing.expectError(error.InvalidAssetPath, Bundle.init(&.{.{ .path = "/a%2fb", .content_type = "text/plain", .bytes = "b" }}));
    try std.testing.expectError(error.InvalidAsset, Bundle.init(&.{.{ .path = "/b", .content_type = "text/plain\r\n", .bytes = "b" }}));
}
