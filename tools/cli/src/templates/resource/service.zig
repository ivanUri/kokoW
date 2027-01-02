//! Business logic for `__NAME__`. It knows nothing about HTTP. Handlers run on
//! several threads, so shared state is locked.
const std = @import("std");

pub const Item = struct { id: u32, name: []const u8 };

pub const __TYPE__Service = struct {
    const capacity = 100;
    const max_name = 64;

    lock: std.atomic.Mutex = .unlocked,
    // Items are only appended, so a name stays valid once handed out.
    names: [capacity][max_name]u8 = undefined,
    lengths: [capacity]u8 = undefined,
    count: u32 = 0,

    fn acquire(self: *__TYPE__Service) void {
        while (!self.lock.tryLock()) std.atomic.spinLoopHint();
    }

    fn item(self: *__TYPE__Service, index: u32) Item {
        return .{ .id = index + 1, .name = self.names[index][0..self.lengths[index]] };
    }

    pub fn create(self: *__TYPE__Service, name: []const u8) error{ InvalidName, Full }!Item {
        if (name.len == 0 or name.len > max_name) return error.InvalidName;
        self.acquire();
        defer self.lock.unlock();
        if (self.count == capacity) return error.Full;
        const index = self.count;
        @memcpy(self.names[index][0..name.len], name);
        self.lengths[index] = @intCast(name.len);
        self.count += 1;
        return self.item(index);
    }

    pub fn find(self: *__TYPE__Service, id: u32) ?Item {
        self.acquire();
        defer self.lock.unlock();
        return if (id == 0 or id > self.count) null else self.item(id - 1);
    }

    /// The caller owns the returned slice.
    pub fn list(self: *__TYPE__Service, allocator: std.mem.Allocator) ![]Item {
        self.acquire();
        defer self.lock.unlock();
        const items = try allocator.alloc(Item, self.count);
        for (items, 0..) |*out, index| out.* = self.item(@intCast(index));
        return items;
    }
};
