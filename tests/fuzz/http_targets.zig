//! Bounded request target fuzzing, including deterministic smoke cases.
const std = @import("std");
const w = @import("kokow");

fn next(state: *u64) u8 {
    state.* = state.* *% 6364136223846793005 +% 1442695040888963407;
    return @truncate(state.* >> 56);
}

fn exercise(bytes: []const u8) void {
    var target: [256]u8 = undefined;
    const length = @min(bytes.len, target.len);
    target[0] = '/';
    if (length > 1) @memcpy(target[1..length], bytes[0 .. length - 1]);
    _ = w.Request.init(.GET, target[0..length], &.{}, "") catch {};
    _ = w.routing.validate(target[0..length]) catch {};
    _ = w.routing.match("/:value", target[0..length]);
}

test "request and routing boundaries survive bounded deterministic inputs" {
    var state: u64 = 0x4b6f6b6f_5766757a;
    var bytes: [255]u8 = undefined;
    for (0..1024) |_| {
        for (&bytes) |*byte| byte.* = next(&state);
        exercise(&bytes);
    }
}

test "fuzz target is bounded for empty and maximal inputs" {
    exercise(&.{});
    var maximal: [255]u8 = undefined;
    @memset(&maximal, 'a');
    exercise(&maximal);
}

fn coverageInput(_: void, smith: *std.testing.Smith) !void {
    var bytes: [255]u8 = undefined;
    exercise(bytes[0..smith.slice(&bytes)]);
}

test "coverage-guided request target parsing" {
    try std.testing.fuzz({}, coverageInput, .{});
}
