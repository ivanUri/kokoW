const w = @import("kokow");

pub fn text(status: w.Status, message: []const u8) w.Response {
    return w.Response.text(message).withStatus(status);
}
