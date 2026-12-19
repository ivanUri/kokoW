//! Optional process-global signal bridge. Async handlers set a lock-free
//! atomic flag only; a normal thread requests controller shutdown.
const std = @import("std");
const builtin = @import("builtin");
const server = @import("server.zig");

const is_windows = builtin.os.tag == .windows;
const is_posix = builtin.os.tag == .linux or builtin.os.tag == .macos;
const Saved = if (is_posix) struct { interrupt: std.posix.Sigaction, terminate: std.posix.Sigaction } else struct {};

var installed: std.atomic.Value(bool) = .init(false);
var signaled: std.atomic.Value(bool) = .init(false);
var stopping: std.atomic.Value(bool) = .init(false);

fn onSignal(_: std.posix.SIG) callconv(.c) void {
    signaled.store(true, .release);
}

const WinHandler = *const fn (u32) callconv(.winapi) c_int;
extern "kernel32" fn SetConsoleCtrlHandler(handler: ?WinHandler, add: c_int) callconv(.winapi) c_int;

fn onConsole(kind: u32) callconv(.winapi) c_int {
    // Ctrl-C and Ctrl-Break. Windows service stop must instead call the
    // controller from the service manager callback. Console-close/logoff
    // impose OS deadlines and deliberately keep their default behavior.
    if (kind != 0 and kind != 1) return 0;
    signaled.store(true, .release);
    return 1;
}

pub const ProcessSignals = struct {
    thread: std.Thread,
    saved: Saved,

    /// One process owner at a time. Caller must keep the controller alive
    /// until deinit joins the bridge and restores the prior handlers.
    pub fn install(controller: *server.ShutdownController) !ProcessSignals {
        if (!is_windows and !is_posix) return error.UnsupportedSignalPlatform;
        if (installed.swap(true, .acq_rel)) return error.SignalsAlreadyInstalled;
        errdefer installed.store(false, .release);
        signaled.store(false, .release);
        stopping.store(false, .release);
        var saved: Saved = undefined;
        if (is_posix) {
            const action: std.posix.Sigaction = .{
                .handler = .{ .handler = onSignal },
                .mask = std.posix.sigemptyset(),
                .flags = 0,
            };
            std.posix.sigaction(.INT, &action, &saved.interrupt);
            std.posix.sigaction(.TERM, &action, &saved.terminate);
        } else if (is_windows) {
            if (SetConsoleCtrlHandler(onConsole, 1) == 0) return error.ConsoleHandlerFailed;
        }
        errdefer restore(&saved);
        return .{ .thread = try std.Thread.spawn(.{}, watch, .{controller}), .saved = saved };
    }

    fn watch(controller: *server.ShutdownController) void {
        while (!stopping.load(.acquire)) {
            if (signaled.load(.acquire)) {
                controller.request();
                return;
            }
            std.Io.sleep(controller.io, .fromMilliseconds(10), .awake) catch return;
        }
    }

    fn restore(saved: *const Saved) void {
        if (is_posix) {
            std.posix.sigaction(.INT, &saved.interrupt, null);
            std.posix.sigaction(.TERM, &saved.terminate, null);
        } else if (is_windows) {
            _ = SetConsoleCtrlHandler(onConsole, 0);
        }
    }

    pub fn deinit(self: *ProcessSignals) void {
        stopping.store(true, .release);
        self.thread.join();
        restore(&self.saved);
        installed.store(false, .release);
        self.* = undefined;
    }
};

test "signal bridge rejects overlapping ownership and forwards a signal" {
    if (!is_windows and !is_posix) return error.SkipZigTest;
    var controller = server.ShutdownController.init(std.testing.io);
    var bridge = try ProcessSignals.install(&controller);
    defer bridge.deinit();
    try std.testing.expectError(error.SignalsAlreadyInstalled, ProcessSignals.install(&controller));
    if (is_posix) onSignal(.TERM) else _ = onConsole(0);
    for (0..200) |_| {
        if (controller.isRequested()) break;
        try std.Io.sleep(std.testing.io, .fromMilliseconds(5), .awake);
    }
    try std.testing.expect(controller.isRequested());
}
