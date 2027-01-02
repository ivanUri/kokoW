//! Process-tree ownership for the native dev watcher.
const std = @import("std");
const builtin = @import("builtin");
const windows = std.os.windows;
const is_windows = builtin.os.tag == .windows;
const is_posix = builtin.os.tag == .linux or builtin.os.tag == .macos;
const Saved = if (is_posix) struct { interrupt: std.posix.Sigaction, terminate: std.posix.Sigaction } else void;

var interrupted: std.atomic.Value(bool) = .init(false);

fn onSignal(_: std.posix.SIG) callconv(.c) void {
    interrupted.store(true, .release);
}

fn onConsole(event: u32) callconv(.winapi) c_int {
    if (event != 0 and event != 1) return 0;
    interrupted.store(true, .release);
    return 1;
}

pub const Interrupt = struct {
    saved: Saved,

    pub fn install() !Interrupt {
        interrupted.store(false, .release);
        if (is_windows) {
            if (Win.SetConsoleCtrlHandler(onConsole, 1) == 0) return error.ConsoleHandlerFailed;
            return .{ .saved = {} };
        }
        if (is_posix) {
            var saved: Saved = undefined;
            const action: std.posix.Sigaction = .{
                .handler = .{ .handler = onSignal },
                .mask = std.posix.sigemptyset(),
                .flags = 0,
            };
            std.posix.sigaction(.INT, &action, &saved.interrupt);
            std.posix.sigaction(.TERM, &action, &saved.terminate);
            return .{ .saved = saved };
        }
        return error.UnsupportedDevPlatform;
    }

    pub fn requested() bool {
        return interrupted.load(.acquire);
    }

    pub fn deinit(self: Interrupt) void {
        if (is_windows) _ = Win.SetConsoleCtrlHandler(onConsole, 0);
        if (is_posix) {
            std.posix.sigaction(.INT, &self.saved.interrupt, null);
            std.posix.sigaction(.TERM, &self.saved.terminate, null);
        }
    }
};

const Win = struct {
    const Limits = extern struct {
        basic: extern struct {
            process_time: i64 = 0,
            job_time: i64 = 0,
            flags: u32 = 0x2000, // JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
            min_working_set: usize = 0,
            max_working_set: usize = 0,
            active_processes: u32 = 0,
            affinity: usize = 0,
            priority: u32 = 0,
            scheduling: u32 = 0,
        } = .{},
        io_counters: [6]u64 = @splat(0),
        memory_limits_and_peaks: [4]usize = @splat(0),
    };

    extern "kernel32" fn SetConsoleCtrlHandler(*const fn (u32) callconv(.winapi) c_int, c_int) callconv(.winapi) c_int;
    extern "kernel32" fn CreateJobObjectW(?*anyopaque, ?[*:0]const u16) callconv(.winapi) ?windows.HANDLE;
    extern "kernel32" fn SetInformationJobObject(windows.HANDLE, u32, *const Limits, u32) callconv(.winapi) c_int;
    extern "kernel32" fn AssignProcessToJobObject(windows.HANDLE, windows.HANDLE) callconv(.winapi) c_int;
    extern "kernel32" fn CloseHandle(windows.HANDLE) callconv(.winapi) c_int;

    fn createJob() !windows.HANDLE {
        const job = CreateJobObjectW(null, null) orelse return error.CreateDevJobFailed;
        errdefer _ = CloseHandle(job);
        const limits: Limits = .{};
        if (SetInformationJobObject(job, 9, &limits, @sizeOf(Limits)) == 0)
            return error.ConfigureDevJobFailed;
        return job;
    }
};

pub const Process = struct {
    child: std.process.Child,
    owner: std.process.Child.Id,
    thread: std.Thread,
    done: std.atomic.Value(bool) = .init(false),
    term: std.process.Child.WaitError!std.process.Child.Term = undefined,

    /// The caller keeps this address stable until finish joins the waiter.
    pub fn start(self: *Process, io: std.Io, argv: []const []const u8) !void {
        const job = if (is_windows) try Win.createJob() else {};
        errdefer if (is_windows) {
            _ = Win.CloseHandle(job);
        };
        var child = try std.process.spawn(io, .{
            .argv = argv,
            .pgid = if (is_posix) 0 else null,
            .start_suspended = is_windows,
        });
        errdefer child.kill(io);
        if (is_windows) {
            if (Win.AssignProcessToJobObject(job, child.id.?) == 0) return error.AssignDevJobFailed;
        }
        self.* = .{
            .child = child,
            .owner = if (is_windows) job else child.id.?,
            .thread = undefined,
        };
        // Resume only after the Windows job owns the process and its future descendants.
        if (is_windows and windows.ntdll.NtResumeThread(child.thread_handle, null) != .SUCCESS)
            return error.ResumeDevProcessFailed;
        self.thread = std.Thread.spawn(.{}, wait, .{ self, io }) catch |err| {
            if (is_posix) std.posix.kill(-self.owner, .KILL) catch {};
            return err;
        };
    }

    fn wait(self: *Process, io: std.Io) void {
        self.term = self.child.wait(io);
        self.done.store(true, .release);
    }

    pub fn finish(self: *Process, io: std.Io) std.process.Child.WaitError!std.process.Child.Term {
        if (is_windows) _ = Win.CloseHandle(self.owner);
        if (is_posix) std.posix.kill(-self.owner, .KILL) catch {};
        self.thread.join();
        defer self.child.kill(io);
        return self.term;
    }
};
