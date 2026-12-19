const w = @import("kokow");
const Client = @import("client.zig").Client;

pub const Lifecycle = struct {
    client: *Client,
    state: State = .configured,

    pub const State = enum { configured, started, stopped };

    pub fn hook(self: *Lifecycle) w.LifecycleHook {
        return .{ .name = "database", .context = self, .start = start, .stop = stop };
    }

    fn start(raw: *anyopaque) !void {
        const self: *Lifecycle = @ptrCast(@alignCast(raw));
        self.state = .started;
    }

    fn stop(raw: *anyopaque) !void {
        const self: *Lifecycle = @ptrCast(@alignCast(raw));
        self.state = .stopped;
    }
};
