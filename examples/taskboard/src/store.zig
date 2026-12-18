const std = @import("std");

pub const max_tasks = 128;
pub const max_title_bytes = 200;

pub const Task = struct {
    id: u32,
    title: [max_title_bytes]u8 = undefined,
    title_len: usize,
    done: bool = false,

    pub fn view(self: *const Task) View {
        return .{ .id = self.id, .title = self.title[0..self.title_len], .done = self.done };
    }
};

pub const View = struct { id: u32, title: []const u8, done: bool };

// The server may dispatch requests concurrently. The store protects mutation
// and returns values/snapshots rather than pointers that outlive the lock.
pub const Store = struct {
    items: [max_tasks]Task = undefined,
    len: usize = 0,
    next_id: u32 = 1,
    mutex: std.atomic.Mutex = .unlocked,

    pub fn create(self: *Store, raw: []const u8) !Task {
        const title = std.mem.trim(u8, raw, " \t\r\n");
        if (title.len == 0 or title.len > max_title_bytes or !std.unicode.utf8ValidateSlice(title))
            return error.InvalidTitle;
        for (title) |c| if (c < 32 or c == 127) return error.InvalidTitle;
        self.lock();
        defer self.unlock();
        if (self.len == max_tasks or self.next_id == std.math.maxInt(u32)) return error.Capacity;
        const task = &self.items[self.len];
        task.* = .{ .id = self.next_id, .title_len = title.len };
        @memcpy(task.title[0..title.len], title);
        self.len += 1;
        self.next_id += 1;
        return task.*;
    }

    pub fn find(self: *Store, id: u32) ?Task {
        self.lock();
        defer self.unlock();
        for (self.items[0..self.len]) |*item| if (item.id == id) return item.*;
        return null;
    }

    pub fn updateDone(self: *Store, id: u32, done: bool) ?Task {
        self.lock();
        defer self.unlock();
        for (self.items[0..self.len]) |*item| {
            if (item.id == id) {
                item.done = done;
                return item.*;
            }
        }
        return null;
    }

    pub fn snapshot(self: *Store, allocator: std.mem.Allocator) ![]View {
        self.lock();
        defer self.unlock();
        const views = try allocator.alloc(View, self.len);
        for (self.items[0..self.len], views) |*task, *view| view.* = task.view();
        return views;
    }

    pub fn remove(self: *Store, id: u32) bool {
        self.lock();
        defer self.unlock();
        for (self.items[0..self.len], 0..) |item, i| {
            if (item.id == id) {
                for (i..self.len - 1) |j| self.items[j] = self.items[j + 1];
                self.len -= 1;
                return true;
            }
        }
        return false;
    }

    fn lock(self: *Store) void {
        while (!self.mutex.tryLock()) std.atomic.spinLoopHint();
    }

    fn unlock(self: *Store) void {
        self.mutex.unlock();
    }
};

test "store copies input, changes status and deletes without reusing IDs" {
    var s: Store = .{};
    var raw = [_]u8{ ' ', 'A', ' ' };
    const first = try s.create(&raw);
    const id = first.id;
    raw[1] = 'B';
    try std.testing.expectEqualStrings("A", first.view().title);
    try std.testing.expect(s.updateDone(id, true).?.done);
    try std.testing.expect(s.find(id).?.done);
    try std.testing.expect(s.remove(id));
    try std.testing.expect(s.find(id) == null);
    try std.testing.expect(!s.remove(id));
    try std.testing.expect((try s.create("new")).id > id);
}

test "store validates and bounds capacity" {
    var s: Store = .{};
    try std.testing.expectError(error.InvalidTitle, s.create("  "));
    try std.testing.expectError(error.InvalidTitle, s.create("bad\nline"));
    var too_long: [max_title_bytes + 1]u8 = undefined;
    @memset(&too_long, 'x');
    try std.testing.expectError(error.InvalidTitle, s.create(&too_long));
    for (0..max_tasks) |_| _ = try s.create("bounded");
    try std.testing.expectError(error.Capacity, s.create("overflow"));
    try std.testing.expect(s.remove(1));
    _ = try s.create("freed slot");
}
