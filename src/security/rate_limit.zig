//! Bounded, application-keyed rate-limit middleware.
//!
//! The framework owns admission semantics and bounded storage. Applications
//! choose the key (IP, principal, route or a composite) and provide a
//! monotonic clock. No unbounded map, process-global state or trusted proxy
//! assumption is introduced here.
const std = @import("std");
const http = @import("../http/root.zig");
const context = @import("../middleware/context.zig");
const chain = @import("../middleware/chain.zig");

pub const max_key_bytes = 128;

pub const Decision = enum {
    allowed,
    limited,
    capacity_exhausted,
    missing_key,
    key_too_long,
};

pub const Entry = struct {
    key: [max_key_bytes]u8 = undefined,
    key_len: usize = 0,
    window_start_ms: u64 = 0,
    requests: usize = 0,
    used: bool = false,
};

pub const Limiter = struct {
    entries: []Entry,
    window_ms: u64,
    max_requests: usize,
    mutex: std.atomic.Mutex = .unlocked,

    pub fn init(entries: []Entry, window_ms: u64, max_requests: usize) !Limiter {
        if (entries.len == 0) return error.InvalidEntryCapacity;
        if (window_ms == 0) return error.InvalidWindow;
        if (max_requests == 0) return error.InvalidRequestLimit;
        for (entries) |*entry| entry.* = .{};
        return .{ .entries = entries, .window_ms = window_ms, .max_requests = max_requests };
    }

    pub fn check(self: *Limiter, key: []const u8, now_ms: u64) Decision {
        return self.checkDetailed(key, now_ms).decision;
    }

    const Result = struct { decision: Decision, retry_ms: u64 = 0 };

    fn checkDetailed(self: *Limiter, key: []const u8, now_ms: u64) Result {
        if (key.len == 0) return .{ .decision = .missing_key };
        if (key.len > max_key_bytes) return .{ .decision = .key_too_long };

        self.lock();
        defer self.unlock();

        var free: ?*Entry = null;
        var expired: ?*Entry = null;
        var earliest_retry = self.window_ms;
        for (self.entries) |*entry| {
            if (!entry.used) {
                if (free == null) free = entry;
                continue;
            }
            const elapsed = now_ms -| entry.window_start_ms;
            if (elapsed >= self.window_ms) {
                if (expired == null) expired = entry;
            } else {
                earliest_retry = @min(earliest_retry, self.window_ms - elapsed);
            }
            if (entry.key_len == key.len and std.mem.eql(u8, entry.key[0..entry.key_len], key)) {
                if (now_ms < entry.window_start_ms or now_ms - entry.window_start_ms >= self.window_ms) {
                    entry.window_start_ms = now_ms;
                    entry.requests = 0;
                }
                if (entry.requests >= self.max_requests) return .{ .decision = .limited, .retry_ms = self.window_ms - (now_ms - entry.window_start_ms) };
                entry.requests += 1;
                return .{ .decision = .allowed };
            }
        }

        const entry = free orelse expired orelse return .{ .decision = .capacity_exhausted, .retry_ms = earliest_retry };
        @memcpy(entry.key[0..key.len], key);
        entry.key_len = key.len;
        entry.window_start_ms = now_ms;
        entry.requests = 1;
        entry.used = true;
        return .{ .decision = .allowed };
    }

    fn lock(self: *Limiter) void {
        while (!self.mutex.tryLock()) std.atomic.spinLoopHint();
    }

    fn unlock(self: *Limiter) void {
        self.mutex.unlock();
    }
};

pub const KeyFn = *const fn (*const context.Context) []const u8;
pub const ClockFn = *const fn () u64;

pub const Policy = struct {
    limiter: *Limiter,
    key: KeyFn,
    now_ms: ClockFn,
};

pub const enforce: chain.Middleware = enforceMiddleware;

/// A `KeyFn` that limits by client IP. Behind a reverse proxy every client
/// shares the proxy's address, so limit in the proxy there instead. An empty
/// key (no address) is rejected.
pub fn peerKey(ctx: *const context.Context) []const u8 {
    return (ctx.clientIp() catch null) orelse "";
}

fn rejected(ctx: *context.Context, result: Limiter.Result) !http.Response {
    return switch (result.decision) {
        .limited, .capacity_exhausted => blk: {
            const seconds = @max(1, result.retry_ms / 1000 + @as(u64, @intFromBool(result.retry_ms % 1000 != 0)));
            if (seconds == 1) break :blk .{
                .status = .too_many_requests,
                .body = "Too many requests",
                .headers = &.{.{ .name = "retry-after", .value = "1" }},
            };
            const value = try std.fmt.allocPrint(ctx.allocator, "{d}", .{seconds});
            errdefer ctx.allocator.free(value);
            const headers = try ctx.allocator.alloc(http.Header, 1);
            headers[0] = .{ .name = "retry-after", .value = value };
            break :blk .{ .status = .too_many_requests, .body = "Too many requests", .headers = headers };
        },
        .missing_key, .key_too_long => http.Response.text("Invalid rate-limit key").withStatus(.bad_request),
        .allowed => unreachable,
    };
}

fn enforceMiddleware(ctx: *context.Context, next: chain.Next) anyerror!http.Response {
    const policy = ctx.service(Policy) orelse
        return http.Response.text("Rate-limit policy unavailable").withStatus(.internal_server_error);
    const result = policy.limiter.checkDetailed(policy.key(ctx), policy.now_ms());
    if (result.decision != .allowed) return rejected(ctx, result);
    return next.run(ctx);
}

test "rate limiter enforces per-key windows with bounded storage" {
    var entries: [2]Entry = undefined;
    var limiter = try Limiter.init(&entries, 100, 2);
    try std.testing.expectEqual(Decision.allowed, limiter.check("alice", 0));
    try std.testing.expectEqual(Decision.allowed, limiter.check("alice", 1));
    try std.testing.expectEqual(Decision.limited, limiter.check("alice", 2));
    try std.testing.expectEqual(Decision.allowed, limiter.check("alice", 100));
    try std.testing.expectEqual(Decision.allowed, limiter.check("bob", 100));
    try std.testing.expectEqual(Decision.capacity_exhausted, limiter.check("carol", 100));
    try std.testing.expectEqual(Decision.allowed, limiter.check("carol", 201));
    try std.testing.expectEqual(Decision.missing_key, limiter.check("", 100));
    var long_key: [max_key_bytes + 1]u8 = undefined;
    try std.testing.expectEqual(Decision.key_too_long, limiter.check(&long_key, 100));
}

test "rate-limit middleware fails closed and returns stable retry response" {
    var entries: [1]Entry = undefined;
    var limiter = try Limiter.init(&entries, 100, 1);
    const callbacks = struct {
        fn key(_: *const context.Context) []const u8 {
            return "alice";
        }
        fn now() u64 {
            return 0;
        }
    };
    const handler = struct {
        fn run(_: *context.Context) !http.Response {
            return http.Response.text("handler");
        }
    }.run;
    const request = try http.Request.init(.GET, "/limited", &.{}, "");

    var ctx_without_policy: context.Context = .{ .allocator = std.testing.allocator, .request = request };
    const missing = try enforceMiddleware(&ctx_without_policy, .{ .middleware = &.{}, .handler = handler });
    try std.testing.expectEqual(http.Status.internal_server_error, missing.status);

    var policy = Policy{ .limiter = &limiter, .key = callbacks.key, .now_ms = callbacks.now };
    var registry = @import("../services/registry.zig").Registry.init(std.testing.allocator);
    defer registry.deinit();
    try registry.provide(Policy, &policy);
    var ctx: context.Context = .{ .allocator = std.testing.allocator, .request = request, .services = &registry };
    try std.testing.expectEqual(http.Status.ok, (try enforceMiddleware(&ctx, .{ .middleware = &.{}, .handler = handler })).status);
    const limited = try enforceMiddleware(&ctx, .{ .middleware = &.{}, .handler = handler });
    try std.testing.expectEqual(http.Status.too_many_requests, limited.status);
    try std.testing.expectEqualStrings("1", limited.headers[0].value);
}

test "retry-after rounds up remaining window rather than hardcoding one second" {
    var entries: [1]Entry = undefined;
    var limiter = try Limiter.init(&entries, 5000, 1);
    try std.testing.expectEqual(Decision.allowed, limiter.check("alice", 100));
    const r = limiter.checkDetailed("alice", 1600);
    try std.testing.expectEqual(@as(u64, 3500), r.retry_ms);
    try std.testing.expectEqual(@as(u64, 3500), limiter.checkDetailed("bob", 1600).retry_ms);
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var ctx: context.Context = .{ .allocator = arena.allocator(), .request = try http.Request.init(.GET, "/", &.{}, "") };
    const response = try rejected(&ctx, r);
    try std.testing.expectEqualStrings("4", response.headers[0].value);
}
