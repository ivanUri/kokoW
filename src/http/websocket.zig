//! HTTP handshake metadata and validation, independent of sockets and RFC6455
//! frame implementation. The runtime uses std.http for the 101 response;
//! applications opt in per route after authentication and origin policy.
const std = @import("std");
const Request = @import("request.zig").Request;
const headers = @import("headers.zig");

pub const OriginPolicy = union(enum) {
    exact: []const u8,
    // Explicit non-browser route; any supplied Origin is rejected.
    absent,
};

pub const Upgrade = struct {
    origin: OriginPolicy,
    subprotocol: ?[]const u8 = null,
    context: *anyopaque,
    /// Borrows the upgraded raw reader/writer for the lifetime of this call.
    /// Preserve socket deadlines; never retain them or attempt HTTP reuse.
    run: *const fn (*anyopaque, *std.Io.Reader, *std.Io.Writer) anyerror!void,
};

pub const Handshake = struct {
    key: []const u8,
    origin: ?[]const u8,
    protocols: ?[]const u8,

    pub fn authorize(self: Handshake, upgrade: Upgrade) !void {
        switch (upgrade.origin) {
            .absent => if (self.origin != null) return error.OriginDenied,
            .exact => |allowed| {
                if (allowed.len == 0 or std.mem.eql(u8, allowed, "null")) return error.OriginDenied;
                if (self.origin == null or !std.mem.eql(u8, self.origin.?, allowed)) return error.OriginDenied;
            },
        }
        if (upgrade.subprotocol) |wanted| {
            if (!headers.isToken(wanted)) return error.InvalidSubprotocol;
            if (!contains(self.protocols orelse "", wanted, false)) return error.SubprotocolNotOffered;
        }
    }
};

fn unique(request: Request, name: []const u8) !?[]const u8 {
    var value: ?[]const u8 = null;
    for (request.headers) |h| {
        if (!std.ascii.eqlIgnoreCase(h.name, name)) continue;
        if (value != null) return error.DuplicateHandshakeHeader;
        value = h.value;
    }
    return value;
}

fn contains(list: []const u8, wanted: []const u8, insensitive: bool) bool {
    var items = std.mem.splitScalar(u8, list, ',');
    while (items.next()) |raw| {
        const item = std.mem.trim(u8, raw, " \t");
        if (if (insensitive) std.ascii.eqlIgnoreCase(item, wanted) else std.mem.eql(u8, item, wanted)) return true;
    }
    return false;
}

pub fn parse(request: Request, http11: bool, body_framing: bool) !?Handshake {
    const upgrade = try unique(request, "upgrade");
    var connection_upgrade = false;
    var connection_close = false;
    var connection_malformed = false;
    for (request.headers) |h| {
        if (!std.ascii.eqlIgnoreCase(h.name, "connection")) continue;
        var tokens = std.mem.splitScalar(u8, h.value, ',');
        while (tokens.next()) |raw| {
            const token = std.mem.trim(u8, raw, " \t");
            if (!headers.isToken(token)) connection_malformed = true;
            if (std.ascii.eqlIgnoreCase(token, "upgrade")) connection_upgrade = true;
            if (std.ascii.eqlIgnoreCase(token, "close")) connection_close = true;
        }
    }
    if (upgrade == null and !connection_upgrade) return null;
    if (upgrade == null) return error.InvalidHandshake;
    if (!std.ascii.eqlIgnoreCase(upgrade.?, "websocket")) return error.UnsupportedUpgrade;
    if (!http11 or request.method != .GET or !connection_upgrade or connection_close or connection_malformed or body_framing) return error.InvalidHandshake;
    const version = (try unique(request, "sec-websocket-version")) orelse return error.UnsupportedVersion;
    if (!std.mem.eql(u8, version, "13")) return error.UnsupportedVersion;
    const key = (try unique(request, "sec-websocket-key")) orelse return error.InvalidHandshake;
    if (key.len != 24) return error.InvalidHandshake;
    var decoded: [16]u8 = undefined;
    const decoder = std.base64.standard.Decoder;
    const size = decoder.calcSizeForSlice(key) catch return error.InvalidHandshake;
    if (size != decoded.len) return error.InvalidHandshake;
    decoder.decode(&decoded, key) catch return error.InvalidHandshake;
    var canonical: [24]u8 = undefined;
    _ = std.base64.standard.Encoder.encode(&canonical, &decoded);
    if (!std.mem.eql(u8, key, &canonical)) return error.InvalidHandshake;
    const origin = try unique(request, "origin");
    const protocols = try unique(request, "sec-websocket-protocol");
    if (protocols) |list| {
        var items = std.mem.splitScalar(u8, list, ',');
        var count: usize = 0;
        while (items.next()) |raw| {
            count += 1;
            const item = std.mem.trim(u8, raw, " \t");
            if (count > 64 or !headers.isToken(item) or contains(items.rest(), item, false)) return error.InvalidSubprotocol;
        }
    }
    return .{ .key = key, .origin = origin, .protocols = protocols };
}
