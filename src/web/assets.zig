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
    /// Prebuilt gzip representation owned by the same manifest as bytes.
    gzip: ?[]const u8 = null,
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
            if (file.gzip) |bytes| if (bytes.len == 0) return error.InvalidAsset;
            for (files[0..i]) |previous| if (std.mem.eql(u8, previous.path, file.path)) return error.DuplicateAsset;
        }
        return .{ .files = files };
    }

    /// Borrows bytes from the bundle; header allocations use the request arena.
    /// Hashes the selected representation on every call; `handler` and `Store`
    /// keep the digest instead.
    pub fn respond(self: Bundle, allocator: std.mem.Allocator, request: http.Request) !http.Response {
        if (refused(request)) |response| return response;
        for (self.files) |file| {
            if (std.mem.eql(u8, file.path, request.path)) return serve(allocator, request, file, null);
        }
        return http.Response.text("Not found").withStatus(.not_found);
    }
};

/// Responses that do not depend on which file was asked for.
fn refused(request: http.Request) ?http.Response {
    if (request.method != .GET and request.method != .HEAD) return .{
        .status = .method_not_allowed,
        .headers = &.{.{ .name = "allow", .value = "GET, HEAD" }},
    };
    if (!canonicalPath(request.path)) return http.Response.text("Not found").withStatus(.not_found);
    return null;
}

const Digest = [64]u8;

fn digestOf(bytes: []const u8) Digest {
    var hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &hash, .{});
    return std.fmt.bytesToHex(hash, .lower);
}

/// Short content identifier for cache-busting URLs such as `/app.js?v=...`.
/// `Store` answers a request carrying the current value as immutable.
pub fn version(bytes: []const u8) [16]u8 {
    return digestOf(bytes)[0..16].*;
}

/// A digest computed once and shared by all request threads. The first caller
/// publishes it; callers that race with that write compute their own copy.
const Slot = struct {
    state: std.atomic.Value(u8) = .init(0),
    digest: Digest = undefined,

    fn get(self: *Slot, bytes: []const u8) Digest {
        if (self.state.load(.acquire) == 2) return self.digest;
        const digest = digestOf(bytes);
        if (self.state.cmpxchgStrong(0, 1, .acquire, .monotonic) == null) {
            self.digest = digest;
            self.state.store(2, .release);
        }
        return digest;
    }
};

/// One slot for the identity bytes and one for the gzip bytes.
const Slots = [2]Slot;

fn serve(allocator: std.mem.Allocator, request: http.Request, file: File, slots: ?*Slots) !http.Response {
    const encoded = if (file.gzip != null) negotiate(request) orelse return .{
        .status = .not_acceptable,
        .headers = &.{ .{ .name = "vary", .value = "Accept-Encoding" }, .{ .name = "cache-control", .value = "no-store" } },
    } else false;
    const bytes = if (encoded) file.gzip.? else file.bytes;
    const count: usize = 2 + @as(usize, @intFromBool(file.cache != .no_store)) +
        @as(usize, @intFromBool(file.gzip != null)) + @as(usize, @intFromBool(encoded));
    const headers = try allocator.alloc(http.Header, count);
    errdefer allocator.free(headers);
    headers[0] = .{ .name = "cache-control", .value = file.cache.value() };
    headers[1] = .{ .name = "x-content-type-options", .value = "nosniff" };
    var next: usize = 2;
    if (file.gzip != null) {
        headers[next] = .{ .name = "vary", .value = "Accept-Encoding" };
        next += 1;
    }
    if (encoded) {
        headers[next] = .{ .name = "content-encoding", .value = "gzip" };
        next += 1;
    }
    if (file.cache != .no_store) {
        const digest = if (slots) |cached| cached[@intFromBool(encoded)].get(bytes) else digestOf(bytes);
        const tag = try std.fmt.allocPrint(allocator, "\"{s}{s}\"", .{ &digest, if (encoded) "-gzip" else "" });
        headers[next] = .{ .name = "etag", .value = tag };
        if (matches(request, tag)) return .{ .status = .not_modified, .content_type = file.content_type, .headers = headers };
    }
    return .{ .content_type = file.content_type, .body = bytes, .headers = headers };
}

/// Files hashed and compressed once, when the application starts. Use it for
/// bytes that exist only at runtime, such as prerendered pages, or to get gzip
/// without a build step. The store owns a copy of everything it serves.
pub const Store = struct {
    arena: std.heap.ArenaAllocator,
    entries: std.StringHashMapUnmanaged(*Entry),

    const Entry = struct {
        file: File,
        version: [16]u8,
        slots: Slots,
    };

    /// Smaller bodies fit in one packet, so compression is not worth it.
    const min_compressed_input = 1024;

    pub fn init(gpa: std.mem.Allocator, files: []const File) !Store {
        _ = try Bundle.init(files);
        var store: Store = .{ .arena = .init(gpa), .entries = .empty };
        errdefer store.arena.deinit();
        const owned = store.arena.allocator();
        for (files) |file| {
            var copy = file;
            copy.path = try owned.dupe(u8, file.path);
            copy.content_type = try owned.dupe(u8, file.content_type);
            copy.bytes = try owned.dupe(u8, file.bytes);
            if (file.gzip) |bytes| {
                copy.gzip = try owned.dupe(u8, bytes);
            } else if (compressible(file.content_type) and file.bytes.len >= min_compressed_input) {
                const packed_bytes = try compress(gpa, file.bytes);
                defer gpa.free(packed_bytes);
                if (packed_bytes.len < file.bytes.len) copy.gzip = try owned.dupe(u8, packed_bytes);
            }
            const entry = try owned.create(Entry);
            entry.* = .{ .file = copy, .version = version(copy.bytes), .slots = .{ .{}, .{} } };
            _ = entry.slots[0].get(copy.bytes);
            if (copy.gzip) |bytes| _ = entry.slots[1].get(bytes);
            try store.entries.put(owned, copy.path, entry);
        }
        return store;
    }

    pub fn deinit(self: *Store) void {
        self.arena.deinit();
        self.* = undefined;
    }

    pub fn contains(self: *const Store, path: []const u8) bool {
        return self.entries.contains(path);
    }

    /// Borrows bytes from the store; header allocations use the request arena.
    pub fn respond(self: *const Store, allocator: std.mem.Allocator, request: http.Request) !http.Response {
        if (refused(request)) |response| return response;
        const entry = self.entries.get(request.path) orelse return http.Response.text("Not found").withStatus(.not_found);
        var file = entry.file;
        if (requestsVersion(request.query, &entry.version)) file.cache = .immutable;
        return serve(allocator, request, file, &entry.slots);
    }
};

fn requestsVersion(query: []const u8, current: []const u8) bool {
    var pairs = std.mem.splitScalar(u8, query, '&');
    while (pairs.next()) |pair| {
        if (std.mem.startsWith(u8, pair, "v=") and std.mem.eql(u8, pair[2..], current)) return true;
    }
    return false;
}

fn compressible(content_type: []const u8) bool {
    if (std.mem.startsWith(u8, content_type, "text/")) return true;
    for ([_][]const u8{ "json", "xml", "javascript" }) |marker| {
        if (std.mem.indexOf(u8, content_type, marker) != null) return true;
    }
    return false;
}

fn compress(gpa: std.mem.Allocator, bytes: []const u8) ![]u8 {
    const flate = std.compress.flate;
    var output: std.Io.Writer.Allocating = try .initCapacity(gpa, 4096);
    defer output.deinit();
    const window = try gpa.alloc(u8, flate.max_window_len);
    defer gpa.free(window);
    const compressor = try gpa.create(flate.Compress);
    defer gpa.destroy(compressor);
    compressor.* = try flate.Compress.init(&output.writer, window, .gzip, .best);
    try compressor.writer.writeAll(bytes);
    try compressor.finish();
    return output.toOwnedSlice();
}

fn quality(raw: []const u8) u16 {
    const trimmed = std.mem.trim(u8, raw, " \t");
    if (trimmed.len < 3 or trimmed.len > 7 or std.ascii.toLower(trimmed[0]) != 'q' or trimmed[1] != '=') return 0;
    const value = trimmed[2..];
    if (value[0] != '0' and value[0] != '1') return 0;
    if (value.len > 1 and value[1] != '.') return 0;
    var result: u16 = if (value[0] == '1') 1000 else 0;
    var scale: u16 = 100;
    if (value.len > 2) for (value[2..]) |digit| {
        if (!std.ascii.isDigit(digit) or (value[0] == '1' and digit != '0')) return 0;
        result += (digit - '0') * scale;
        scale /= 10;
    };
    return result;
}

/// Null means all supported representations are excluded.
fn negotiate(request: http.Request) ?bool {
    var gzip: ?u16 = null;
    var identity: ?u16 = null;
    var wildcard: ?u16 = null;
    for (request.headers) |header| {
        if (!std.ascii.eqlIgnoreCase(header.name, "accept-encoding")) continue;
        var list = std.mem.splitScalar(u8, header.value, ',');
        while (list.next()) |entry| {
            var parts = std.mem.splitScalar(u8, entry, ';');
            const coding = std.mem.trim(u8, parts.first(), " \t");
            const score = if (parts.next()) |parameter| quality(parameter) else 1000;
            const slot = if (std.ascii.eqlIgnoreCase(coding, "gzip")) &gzip else if (std.ascii.eqlIgnoreCase(coding, "identity")) &identity else if (std.mem.eql(u8, coding, "*")) &wildcard else continue;
            const value = if (parts.next() == null) score else 0;
            slot.* = if (slot.*) |previous| @min(previous, value) else value;
        }
    }
    const plain_score = identity orelse if (wildcard == 0) @as(u16, 0) else 1000;
    const gzip_score = gzip orelse wildcard orelse 0;
    if (gzip_score != 0 and gzip_score >= plain_score) return true;
    return if (plain_score != 0) false else null;
}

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
    const bundle = comptime blk: {
        // Validation compares every pair of paths.
        @setEvalBranchQuota(10_000 + files.len * 2_000 + files.len * files.len * 200);
        break :blk Bundle.init(files) catch @compileError("invalid static asset manifest");
    };
    return struct {
        var slots: [files.len]Slots = @splat(.{ .{}, .{} });

        fn respond(ctx: *context.Context) !http.Response {
            if (refused(ctx.request)) |response| return response;
            for (bundle.files, 0..) |file, i| {
                if (std.mem.eql(u8, file.path, ctx.request.path)) return serve(ctx.allocator, ctx.request, file, &slots[i]);
            }
            return http.Response.text("Not found").withStatus(.not_found);
        }
    }.respond;
}

test "asset bundle rejects traversal, duplicates and header injection" {
    const file = File{ .path = "/a.txt", .content_type = "text/plain", .bytes = "a" };
    try std.testing.expectError(error.DuplicateAsset, Bundle.init(&.{ file, file }));
    try std.testing.expectError(error.InvalidAssetPath, Bundle.init(&.{.{ .path = "/a/../b", .content_type = "text/plain", .bytes = "b" }}));
    try std.testing.expectError(error.InvalidAssetPath, Bundle.init(&.{.{ .path = "/a%2fb", .content_type = "text/plain", .bytes = "b" }}));
    try std.testing.expectError(error.InvalidAsset, Bundle.init(&.{.{ .path = "/b", .content_type = "text/plain\r\n", .bytes = "b" }}));
}

test "store compresses once, revalidates and serves versioned URLs as immutable" {
    const allocator = std.testing.allocator;
    const line = "<p>hello</p>\n";
    var repeated: [line.len * 200]u8 = undefined;
    for (0..200) |i| @memcpy(repeated[i * line.len ..][0..line.len], line);
    const body: []const u8 = &repeated;
    var store = try Store.init(allocator, &.{
        .{ .path = "/page", .content_type = "text/html; charset=utf-8", .bytes = body, .cache = .revalidate },
        .{ .path = "/photo.png", .content_type = "image/png", .bytes = body, .cache = .revalidate },
    });
    defer store.deinit();
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const gzip_request = try http.Request.init(.GET, "/page", &.{.{ .name = "accept-encoding", .value = "gzip" }}, "");
    const packed_response = try store.respond(a, gzip_request);
    try std.testing.expect(packed_response.body.len < body.len);
    var input: std.Io.Reader = .fixed(packed_response.body);
    var window: [std.compress.flate.max_window_len]u8 = undefined;
    var decompressor: std.compress.flate.Decompress = .init(&input, .gzip, &window);
    const unpacked = try decompressor.reader.allocRemaining(a, .unlimited);
    try std.testing.expectEqualStrings(body, unpacked);

    const plain = try store.respond(a, try http.Request.init(.GET, "/page", &.{}, ""));
    try std.testing.expectEqualStrings(body, plain.body);
    try std.testing.expectEqualStrings("public, max-age=0, must-revalidate", plain.headers[0].value);
    const tag = plain.headers[plain.headers.len - 1].value;
    const again = try store.respond(a, try http.Request.init(.GET, "/page", &.{.{ .name = "if-none-match", .value = tag }}, ""));
    try std.testing.expectEqual(http.Status.not_modified, again.status);

    const current = version(body);
    const target = try std.fmt.allocPrint(a, "/page?v={s}", .{&current});
    const pinned = try store.respond(a, try http.Request.init(.GET, target, &.{}, ""));
    try std.testing.expectEqualStrings("public, max-age=31536000, immutable", pinned.headers[0].value);
    const stale = try store.respond(a, try http.Request.init(.GET, "/page?v=0000000000000000", &.{}, ""));
    try std.testing.expectEqualStrings("public, max-age=0, must-revalidate", stale.headers[0].value);

    const image = try store.respond(a, try http.Request.init(.GET, "/photo.png", &.{.{ .name = "accept-encoding", .value = "gzip" }}, ""));
    try std.testing.expectEqualStrings(body, image.body);
    try std.testing.expect(!store.contains("/missing"));
}
