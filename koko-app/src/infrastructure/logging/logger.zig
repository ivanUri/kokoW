const std = @import("std");

pub const Logger = struct {
    service: []const u8 = "koko-app",

    pub fn info(self: *const Logger, message: []const u8) void {
        std.log.info("{s}: {s}", .{ self.service, message });
    }

    pub fn warn(self: *const Logger, message: []const u8) void {
        std.log.warn("{s}: {s}", .{ self.service, message });
    }
};
