//! JSON Web Tokens signed with HMAC-SHA256. Only `HS256` is accepted, so a
//! token cannot choose its own algorithm.
const std = @import("std");
const Hmac = std.crypto.auth.hmac.sha2.HmacSha256;
const base64 = std.base64.url_safe_no_pad;

pub const min_secret_bytes = 32;
pub const max_token_bytes = 8 * 1024;
const header_segment = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9"; // {"alg":"HS256","typ":"JWT"}

pub const Error = error{ WeakSecret, InvalidToken, ExpiredToken, TokenNotYetValid, OutOfMemory };

/// `claims` is any JSON-serializable struct with `exp` (Unix seconds). A token
/// that `verify` would always reject is not created. The caller owns the result.
pub fn sign(allocator: std.mem.Allocator, claims: anytype, secret: []const u8) ![]u8 {
    if (secret.len < min_secret_bytes) return error.WeakSecret;
    const payload = try std.json.Stringify.valueAlloc(allocator, claims, .{});
    defer allocator.free(payload);
    if (std.json.parseFromSlice(Times, allocator, payload, .{ .ignore_unknown_fields = true })) |times| {
        times.deinit();
    } else |err| return if (err == error.OutOfMemory) error.OutOfMemory else error.MissingExpiry;
    const payload_len = base64.Encoder.calcSize(payload.len);
    const signature_len = base64.Encoder.calcSize(Hmac.mac_length);
    const signed_len = header_segment.len + 1 + payload_len;
    if (signed_len + 1 + signature_len > max_token_bytes) return error.TokenTooLarge;
    const token = try allocator.alloc(u8, signed_len + 1 + signature_len);
    @memcpy(token[0..header_segment.len], header_segment);
    token[header_segment.len] = '.';
    _ = base64.Encoder.encode(token[header_segment.len + 1 .. signed_len], payload);
    var mac: [Hmac.mac_length]u8 = undefined;
    Hmac.create(&mac, token[0..signed_len], secret);
    token[signed_len] = '.';
    _ = base64.Encoder.encode(token[signed_len + 1 ..], &mac);
    return token;
}

const Times = struct { exp: i64, nbf: ?i64 = null };

/// Checks the signature, `exp` and `nbf` against `now` (Unix seconds) and
/// returns the claims. Release them with `deinit`.
pub fn verify(comptime T: type, allocator: std.mem.Allocator, token: []const u8, secret: []const u8, now: i64) Error!std.json.Parsed(T) {
    if (secret.len < min_secret_bytes) return error.WeakSecret;
    if (token.len > max_token_bytes) return error.InvalidToken;
    var parts = std.mem.splitScalar(u8, token, '.');
    const header = parts.next().?;
    const payload = parts.next() orelse return error.InvalidToken;
    const signature = parts.next() orelse return error.InvalidToken;
    if (parts.next() != null) return error.InvalidToken;

    var expected: [Hmac.mac_length]u8 = undefined;
    Hmac.create(&expected, token[0 .. header.len + 1 + payload.len], secret);
    var actual: [Hmac.mac_length]u8 = undefined;
    const size = base64.Decoder.calcSizeForSlice(signature) catch return error.InvalidToken;
    if (size != actual.len) return error.InvalidToken;
    base64.Decoder.decode(&actual, signature) catch return error.InvalidToken;
    if (!std.crypto.timing_safe.eql([Hmac.mac_length]u8, expected, actual)) return error.InvalidToken;

    // Read the header only once it is known to be signed. Other libraries order
    // its members differently.
    if (!std.mem.eql(u8, header, header_segment)) try checkHeader(allocator, header);

    const length = base64.Decoder.calcSizeForSlice(payload) catch return error.InvalidToken;
    const json = try allocator.alloc(u8, length);
    defer allocator.free(json);
    base64.Decoder.decode(json, payload) catch return error.InvalidToken;

    const times = std.json.parseFromSlice(Times, allocator, json, .{ .ignore_unknown_fields = true }) catch |err|
        return if (err == error.OutOfMemory) error.OutOfMemory else error.InvalidToken;
    defer times.deinit();
    if (now >= times.value.exp) return error.ExpiredToken;
    if (times.value.nbf) |not_before| if (now < not_before) return error.TokenNotYetValid;

    return std.json.parseFromSlice(T, allocator, json, .{ .ignore_unknown_fields = true, .allocate = .alloc_always }) catch |err|
        return if (err == error.OutOfMemory) error.OutOfMemory else error.InvalidToken;
}

fn checkHeader(allocator: std.mem.Allocator, segment: []const u8) Error!void {
    const length = base64.Decoder.calcSizeForSlice(segment) catch return error.InvalidToken;
    const json = try allocator.alloc(u8, length);
    defer allocator.free(json);
    base64.Decoder.decode(json, segment) catch return error.InvalidToken;
    const Header = struct { alg: []const u8, crit: ?[]const []const u8 = null };
    const header = std.json.parseFromSlice(Header, allocator, json, .{ .ignore_unknown_fields = true }) catch |err|
        return if (err == error.OutOfMemory) error.OutOfMemory else error.InvalidToken;
    defer header.deinit();
    if (!std.mem.eql(u8, header.value.alg, "HS256") or header.value.crit != null) return error.InvalidToken;
}

test "tokens round-trip and tampering, expiry and other algorithms are rejected" {
    const allocator = std.testing.allocator;
    const secret = "0123456789abcdef0123456789abcdef";
    const Claims = struct { sub: []const u8, exp: i64 };
    const token = try sign(allocator, Claims{ .sub = "an", .exp = 100 }, secret);
    defer allocator.free(token);
    const claims = try verify(Claims, allocator, token, secret, 99);
    defer claims.deinit();
    try std.testing.expectEqualStrings("an", claims.value.sub);
    try std.testing.expectError(error.ExpiredToken, verify(Claims, allocator, token, secret, 100));
    try std.testing.expectError(error.InvalidToken, verify(Claims, allocator, token, "fedcba9876543210fedcba9876543210", 1));
    try std.testing.expectError(error.WeakSecret, sign(allocator, .{}, "short"));

    const tampered = try allocator.dupe(u8, token);
    defer allocator.free(tampered);
    tampered[header_segment.len + 3] ^= 1;
    try std.testing.expectError(error.InvalidToken, verify(Claims, allocator, tampered, secret, 1));
    // {"alg":"none"} with an empty signature.
    try std.testing.expectError(error.InvalidToken, verify(Claims, allocator, "eyJhbGciOiJub25lIn0.e30.", secret, 1));
}
