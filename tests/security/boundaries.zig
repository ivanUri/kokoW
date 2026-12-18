//! Deterministic hostile-input and optional-policy coverage.
const std = @import("std");
const w = @import("kokow");

test "HTTP primitives reject request-target control and delimiter injection" {
    const invalid_targets = [_][]const u8{
        "http://example.test/",
        "/line\r\nbreak",
        "/fragment#hidden",
        "/bad%zz",
    };
    for (invalid_targets) |target| {
        try std.testing.expectError(error.InvalidTarget, w.Request.init(.GET, target, &.{}, ""));
    }
    try std.testing.expect(!w.http.isHeaderValue("safe\r\nX-Injected: yes"));
    try std.testing.expect(!w.http.isToken("bad header"));
}

test "security policy failures are explicit decisions" {
    const policy = w.security.policy.Policy{ .evaluate = w.security.policy.denyAll };
    try std.testing.expectEqual(
        w.security.policy.Decision.deny,
        policy.check(.{ .method = "GET", .target = "/admin" }),
    );
}
