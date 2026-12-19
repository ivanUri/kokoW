const dto = @import("dto.zig");

pub const Service = struct {
    pub fn echo(_: *const Service, input: dto.EchoRequest) dto.EchoResponse {
        return .{ .message = input.message };
    }
};
