const std = @import("std");
const w = @import("kokow");

const credentials = w.security.credentials;
pub const capacity = 64;
const max_ttl_ms = 30 * std.time.ms_per_day;

pub fn wallNow() u64 {
    // Only clock reads use this handle; socket and database work retain their
    // application-owned Io. Absolute expiration survives a restart.
    const io = std.Io.Threaded.global_single_threaded.io();
    return @intCast(@max(0, std.Io.Clock.real.now(io).toMilliseconds()));
}

/// One line per identity: an opaque principal, random 64-hex bearer, and
/// Unix expiration seconds. Multiple tokens may deliberately share one
/// principal during rotation. Empty config exposes no protected data.
pub fn load(store: *credentials.Store, env: *const w.env.Environment, io: std.Io, allocator: std.mem.Allocator, production: bool) !void {
    if (production and env.get("KOKOW_API_IDENTITIES") != null) return error.IdentityFileRequired;
    var secret = (try env.secret(allocator, io, "KOKOW_API_IDENTITIES", 16 * 1024)) orelse return;
    defer secret.deinit();
    try parse(store, secret.bytes, wallNow());
}

fn parse(store: *credentials.Store, bytes: []const u8, now: u64) !void {
    var lines = std.mem.splitScalar(u8, bytes, '\n');
    var count: usize = 0;
    while (lines.next()) |line| {
        var fields = std.mem.tokenizeAny(u8, line, " \t\r");
        const owner = fields.next() orelse continue;
        const token = fields.next() orelse return error.InvalidIdentityRecord;
        const raw_expiry = fields.next() orelse return error.InvalidIdentityRecord;
        if (fields.next() != null or !validOwner(owner)) return error.InvalidIdentityRecord;
        count += 1;
        if (count > capacity) return error.IdentityCapacityExceeded;
        for (raw_expiry) |character| if (!std.ascii.isDigit(character)) return error.InvalidIdentityExpiry;
        const expiry_seconds = try std.fmt.parseInt(u64, raw_expiry, 10);
        const expiry = try std.math.mul(u64, expiry_seconds, std.time.ms_per_s);
        // Expired records remain inert after a restart. Future records cannot
        // accidentally issue a key with an effectively unlimited lifetime.
        if (expiry <= now) continue;
        if (expiry - now > max_ttl_ms) return error.InvalidIdentityExpiry;
        try store.registerBearer(token, owner, now, expiry - now);
    }
}

fn validOwner(owner: []const u8) bool {
    if (owner.len == 0 or owner.len > 64) return false;
    for (owner) |c| {
        if (!std.ascii.isAlphanumeric(c) and c != '_' and c != '-') return false;
    }
    return true;
}

test "identity loader rejects unsafe principal names and excessive validity" {
    var entries: [2]credentials.Entry = undefined;
    var store = try credentials.Store.init(&entries);
    const token = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    try std.testing.expectError(error.InvalidIdentityRecord, parse(&store, "x/y " ++ token ++ " 20", 1000));
    try std.testing.expectError(error.InvalidIdentityExpiry, parse(&store, "alice " ++ token ++ " 99999999999", 1000));
    try parse(&store, "alice " ++ token ++ " 20", 1000);
    try std.testing.expectError(error.TokenCollision, parse(&store, "bob " ++ token ++ " 20", 1000));
}
