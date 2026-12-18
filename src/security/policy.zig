//! Security extension point. Authentication and authorization stay optional.
const std = @import("std");

pub const Decision = enum { allow, deny };

pub const Input = struct {
    method: []const u8,
    target: []const u8,
    principal: ?[]const u8 = null,
};

pub const Evaluator = *const fn (Input) Decision;

pub const Policy = struct {
    evaluate: Evaluator,

    pub fn check(self: Policy, input: Input) Decision {
        return self.evaluate(input);
    }
};

pub fn denyAll(_: Input) Decision {
    return .deny;
}

test "security policy is an explicit optional boundary" {
    const policy = Policy{ .evaluate = denyAll };
    try std.testing.expectEqual(Decision.deny, policy.check(.{ .method = "GET", .target = "/" }));
}
