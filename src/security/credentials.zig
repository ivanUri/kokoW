//! Optional bounded process-local opaque credential provider. Applications
//! authenticate the user before issuing a credential and own persistence,
//! authorization, clock selection and lifecycle. No password/JWT parsing.
const std = @import("std");
const http = @import("../http/root.zig");
const context = @import("../middleware/context.zig");
const chain = @import("../middleware/chain.zig");
const auth = @import("auth.zig");

pub const Kind = enum { bearer, session };
pub const Token = [64]u8;
const Digest = [32]u8;
pub const max_principal_bytes = 128;
pub const cookie_name = "__Host-kokow-session";

pub const Issued = struct {
    token: Token,
    // Return separately to the same-origin client; never put it in a URL.
    csrf: ?Token,
    expires_ms: u64,
};

pub const Entry = struct {
    used: bool = false,
    kind: Kind = .bearer,
    digest: Digest = @splat(0),
    csrf_digest: Digest = @splat(0),
    principal: [max_principal_bytes]u8 = @splat(0),
    principal_len: usize = 0,
    expires_ms: u64 = 0,
};

fn digest(token: Token) Digest {
    var result: Digest = undefined;
    std.crypto.hash.sha2.Sha256.hash(&token, &result, .{});
    return result;
}

fn tokenFrom(raw: []const u8) ?Token {
    if (raw.len != 64) return null;
    for (raw) |c| switch (c) {
        '0'...'9', 'a'...'f' => {},
        else => return null,
    };
    return raw[0..64].*;
}

fn generate(io: std.Io) !Token {
    var random: [32]u8 = undefined;
    try io.randomSecure(&random);
    return std.fmt.bytesToHex(random, .lower);
}

const Identity = struct {
    principal: [max_principal_bytes]u8,
    len: usize,
};
const Verification = union(enum) { invalid, csrf_denied, authenticated: Identity };

/// Caller owns entries for the whole store lifetime. Do not copy an active
/// store or inspect/modify backing entries while requests are in flight.
pub const Store = struct {
    entries: []Entry,
    mutex: std.atomic.Mutex = .unlocked,

    pub fn init(entries: []Entry) !Store {
        if (entries.len == 0) return error.InvalidCapacity;
        for (entries) |*entry| entry.* = .{};
        return .{ .entries = entries };
    }

    fn lock(self: *Store) void {
        while (!self.mutex.tryLock()) std.atomic.spinLoopHint();
    }

    /// TTL is bounded by u64 arithmetic. Caller supplies a monotonic clock
    /// consistent with policy.now_ms; credentials deliberately do not survive restart.
    pub fn issue(self: *Store, io: std.Io, kind: Kind, principal: []const u8, now_ms: u64, ttl_ms: u64) !Issued {
        const token = try generate(io);
        const csrf = if (kind == .session) try generate(io) else null;
        const expires = try self.insert(kind, token, csrf, principal, now_ms, ttl_ms);
        return .{ .token = token, .csrf = csrf, .expires_ms = expires };
    }

    /// Provision a pre-issued random bearer from a trusted secret store.
    /// The caller retains the input; only its digest stays in this store.
    /// Use the same clock as the Policy and never pass passwords as bearers.
    pub fn registerBearer(self: *Store, raw: []const u8, principal: []const u8, now_ms: u64, ttl_ms: u64) !void {
        const token = tokenFrom(raw) orelse return error.InvalidCredential;
        _ = try self.insert(.bearer, token, null, principal, now_ms, ttl_ms);
    }

    fn insert(self: *Store, kind: Kind, token: Token, csrf: ?Token, principal: []const u8, now_ms: u64, ttl_ms: u64) !u64 {
        if (principal.len == 0 or principal.len > max_principal_bytes) return error.InvalidPrincipal;
        if (ttl_ms == 0) return error.InvalidLifetime;
        const expires = std.math.add(u64, now_ms, ttl_ms) catch return error.InvalidLifetime;
        const hashed = digest(token);
        self.lock();
        defer self.mutex.unlock();
        var slot: ?*Entry = null;
        for (self.entries) |*entry| {
            if (entry.used and std.crypto.timing_safe.eql(Digest, entry.digest, hashed)) return error.TokenCollision;
            if (slot == null and (!entry.used or now_ms >= entry.expires_ms)) slot = entry;
        }
        const entry = slot orelse return error.CapacityExhausted;
        entry.* = .{ .used = true, .kind = kind, .digest = hashed, .csrf_digest = if (csrf) |t| digest(t) else @splat(0), .principal_len = principal.len, .expires_ms = expires };
        @memcpy(entry.principal[0..principal.len], principal);
        return expires;
    }

    /// Revocation prevents subsequent requests; it cannot roll back an
    /// already authorized in-flight request.
    pub fn revoke(self: *Store, token: Token) bool {
        const hashed = digest(token);
        self.lock();
        defer self.mutex.unlock();
        for (self.entries) |*entry| {
            if (entry.used and std.crypto.timing_safe.eql(Digest, entry.digest, hashed)) {
                entry.* = .{};
                return true;
            }
        }
        return false;
    }

    fn verify(self: *Store, kind: Kind, token: Token, now_ms: u64, needs_csrf: bool, csrf: ?Token) Verification {
        const hashed = digest(token);
        const csrf_hash = if (csrf) |value| digest(value) else null;
        self.lock();
        defer self.mutex.unlock();
        for (self.entries) |*entry| {
            if (!entry.used or !std.crypto.timing_safe.eql(Digest, entry.digest, hashed)) continue;
            if (entry.kind != kind or now_ms >= entry.expires_ms) return .invalid;
            if (needs_csrf and (csrf_hash == null or !std.crypto.timing_safe.eql(Digest, entry.csrf_digest, csrf_hash.?))) return .csrf_denied;
            return .{ .authenticated = .{ .principal = entry.principal, .len = entry.principal_len } };
        }
        return .invalid;
    }
};

pub const Policy = struct {
    store: *Store,
    kind: Kind,
    now_ms: *const fn () u64,
    authorize: ?auth.AuthorizeFn = null,
};

fn uniqueHeader(request: http.Request, name: []const u8) !?[]const u8 {
    var result: ?[]const u8 = null;
    for (request.headers) |h| {
        if (!std.ascii.eqlIgnoreCase(h.name, name)) continue;
        if (result != null) return error.DuplicateHeader;
        result = h.value;
    }
    return result;
}

fn bearer(request: http.Request) !?Token {
    const value = (try uniqueHeader(request, "authorization")) orelse return null;
    if (value.len != 71 or !std.ascii.eqlIgnoreCase(value[0..7], "Bearer ")) return error.InvalidCredential;
    return tokenFrom(value[7..]) orelse error.InvalidCredential;
}

fn session(request: http.Request) !?Token {
    var result: ?Token = null;
    for (request.headers) |h| {
        if (!std.ascii.eqlIgnoreCase(h.name, "cookie")) continue;
        var pairs = std.mem.splitScalar(u8, h.value, ';');
        while (pairs.next()) |raw| {
            const pair = std.mem.trim(u8, raw, " \t");
            const eq = std.mem.findScalar(u8, pair, '=') orelse continue;
            if (!std.mem.eql(u8, std.mem.trim(u8, pair[0..eq], " \t"), cookie_name)) continue;
            if (result != null) return error.DuplicateCookie;
            result = tokenFrom(pair[eq + 1 ..]) orelse return error.InvalidCredential;
        }
    }
    return result;
}

/// Secure, host-only, HttpOnly cookie; serve only over HTTPS. The application
/// is responsible for returning Cache-Control: no-store and revoking on logout.
pub fn sessionCookie(allocator: std.mem.Allocator, token: Token, max_age_seconds: u32) ![]u8 {
    if (tokenFrom(&token) == null or max_age_seconds == 0) return error.InvalidCredential;
    return std.fmt.allocPrint(allocator, cookie_name ++ "={s}; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age={d}", .{ token, max_age_seconds });
}

pub const clear_session_cookie = cookie_name ++ "=; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=0";

fn unauthorized(kind: Kind) http.Response {
    if (kind == .bearer) return .{
        .status = .unauthorized,
        .body = "Unauthorized",
        .headers = &.{ .{ .name = "www-authenticate", .value = "Bearer" }, .{ .name = "cache-control", .value = "no-store" } },
    };
    return .{ .status = .unauthorized, .body = "Unauthorized", .headers = &.{.{ .name = "cache-control", .value = "no-store" }} };
}

pub const require: chain.Middleware = enforce;
pub const requireBearer: chain.Middleware = enforceBearer;
pub const requireSession: chain.Middleware = enforceSession;

fn enforce(ctx: *context.Context, next: chain.Next) anyerror!http.Response {
    return enforceKind(ctx, next, null);
}
fn enforceBearer(ctx: *context.Context, next: chain.Next) anyerror!http.Response {
    return enforceKind(ctx, next, .bearer);
}
fn enforceSession(ctx: *context.Context, next: chain.Next) anyerror!http.Response {
    return enforceKind(ctx, next, .session);
}
fn enforceKind(ctx: *context.Context, next: chain.Next, explicit_kind: ?Kind) anyerror!http.Response {
    ctx.principal = null;
    const policy = ctx.service(Policy) orelse return http.Response.text("Credential policy unavailable").withStatus(.internal_server_error);
    const kind = explicit_kind orelse policy.kind;
    const token = (switch (kind) {
        .bearer => bearer(ctx.request),
        .session => session(ctx.request),
    } catch return unauthorized(kind)) orelse return unauthorized(kind);
    const needs_csrf = kind == .session and switch (ctx.request.method) {
        .GET, .HEAD, .OPTIONS => false,
        else => true,
    };
    const csrf = if (needs_csrf) blk: {
        const value = uniqueHeader(ctx.request, "x-csrf-token") catch break :blk null;
        break :blk if (value) |v| tokenFrom(v) else null;
    } else null;
    switch (policy.store.verify(kind, token, policy.now_ms(), needs_csrf, csrf)) {
        .invalid => return unauthorized(kind),
        .csrf_denied => return http.Response.text("Forbidden").withStatus(.forbidden),
        .authenticated => |identity| {
            if (policy.authorize) |authorize| if (!authorize(ctx.request, identity.principal[0..identity.len]))
                return http.Response.text("Forbidden").withStatus(.forbidden);
            // Copy before the store can revoke/reuse its slot. Request arena
            // keeps the principal valid through response serialization.
            ctx.principal = try ctx.allocator.dupe(u8, identity.principal[0..identity.len]);
            var response = try next.run(ctx);
            // Credentials must never accidentally turn a private response
            // into a shared-cache asset. Preserve unrelated headers.
            var count: usize = 1;
            for (response.headers) |h| if (!std.ascii.eqlIgnoreCase(h.name, "cache-control")) {
                count += 1;
            };
            const response_headers = try ctx.allocator.alloc(http.Header, count);
            response_headers[0] = .{ .name = "cache-control", .value = "no-store" };
            var index: usize = 1;
            for (response.headers) |h| {
                if (std.ascii.eqlIgnoreCase(h.name, "cache-control")) continue;
                response_headers[index] = h;
                index += 1;
            }
            response.headers = response_headers;
            return response;
        },
    }
}

test "store bounds issuance and reuses only revoked or expired credentials" {
    var entries: [1]Entry = undefined;
    var store = try Store.init(&entries);
    const first = try store.issue(std.testing.io, .bearer, "alice", 100, 10);
    try std.testing.expectError(error.CapacityExhausted, store.issue(std.testing.io, .bearer, "bob", 109, 10));
    try std.testing.expect(store.verify(.bearer, first.token, 109, false, null) == .authenticated);
    try std.testing.expect(store.verify(.session, first.token, 109, false, null) == .invalid);
    try std.testing.expect(store.verify(.bearer, first.token, 110, false, null) == .invalid);
    const second = try store.issue(std.testing.io, .session, "bob", 110, 10);
    try std.testing.expect(store.verify(.session, second.token, 111, true, first.token) == .csrf_denied);
    try std.testing.expect(store.verify(.session, second.token, 111, true, second.csrf) == .authenticated);
    try std.testing.expect(store.revoke(second.token));
    try std.testing.expect(!store.revoke(second.token));
    try std.testing.expect(store.verify(.session, second.token, 111, false, null) == .invalid);
    try std.testing.expectError(error.InvalidLifetime, store.issue(std.testing.io, .session, "bob", std.math.maxInt(u64), 1));
}

test "cookie is host only with secure flags and bounded token syntax" {
    const token: Token = @splat('a');
    const cookie = try sessionCookie(std.testing.allocator, token, 60);
    defer std.testing.allocator.free(cookie);
    try std.testing.expect(std.mem.endsWith(u8, cookie, "; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=60"));
    try std.testing.expectError(error.InvalidCredential, sessionCookie(std.testing.allocator, @splat('\r'), 60));
}

test "pre-issued bearer uses the common verifier, duplicate checks and expiry" {
    var entries: [2]Entry = undefined;
    var store = try Store.init(&entries);
    const token: Token = @splat('a');
    try std.testing.expectError(error.InvalidCredential, store.registerBearer("short", "alice", 10, 100));
    try store.registerBearer(&token, "alice", 10, 100);
    try std.testing.expectError(error.TokenCollision, store.registerBearer(&token, "bob", 10, 100));
    try std.testing.expect(store.verify(.bearer, token, 109, false, null) == .authenticated);
    try std.testing.expect(store.verify(.bearer, token, 110, false, null) == .invalid);
    try std.testing.expect(store.verify(.session, token, 109, false, null) == .invalid);
}
