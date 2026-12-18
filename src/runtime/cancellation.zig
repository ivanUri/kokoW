//! Thread-safe request cancellation signal.
const std = @import("std");

pub const Token = struct {
    canceled: std.atomic.Value(bool) = .init(false),

    pub fn cancel(self: *Token) void {
        self.canceled.store(true, .release);
    }

    pub fn isCanceled(self: *const Token) bool {
        return self.canceled.load(.acquire);
    }

    pub fn check(self: *const Token) !void {
        if (self.isCanceled()) return error.Canceled;
    }
};

test "cancellation token is initially live and becomes sticky" {
    var token = Token{};
    try token.check();
    token.cancel();
    try std.testing.expect(token.isCanceled());
    try std.testing.expectError(error.Canceled, token.check());
}
