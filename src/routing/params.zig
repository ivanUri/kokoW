//! Fixed-capacity route parameter storage; values borrow the request target.
const std = @import("std");

pub const max_params = 16;
pub const Param = struct { name: []const u8, value: []const u8 };

pub const Params = struct {
    values: [max_params]Param = undefined,
    len: usize = 0,

    pub fn get(self: *const Params, name: []const u8) ?[]const u8 {
        for (self.values[0..self.len]) |param| {
            if (std.mem.eql(u8, param.name, name)) return param.value;
        }
        return null;
    }
};

test "params lookup is bounded and borrowed" {
    var value: Params = .{};
    value.values[0] = .{ .name = "id", .value = "42" };
    value.len = 1;
    try std.testing.expectEqualStrings("42", value.get("id").?);
}
