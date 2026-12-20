const std = @import("std");
const w = @import("kokow");
const contract = @import("contract");

pub const Item = contract.Item;
pub const CreateItem = contract.CreateItem;
pub const UpdateItem = contract.UpdateItem;
pub const ListItemsInput = contract.ListItemsInput;

pub const ListOptions = struct {
    limit: u32,
    offset: u32,
    sort: Sort,
    filter_buffer: [200]u8 = undefined,
    filter_len: usize = 0,

    pub const Sort = enum { id_asc, id_desc, name_asc, name_desc };

    pub fn parse(input: ListItemsInput) !ListOptions {
        var options: ListOptions = .{
            .limit = try boundedInt(input.limit orelse "25", 1, 100),
            .offset = try boundedInt(input.offset orelse "0", 0, 10_000),
            .sort = std.meta.stringToEnum(Sort, input.sort orelse "id_asc") orelse return error.InvalidField,
        };
        if (input.filter) |raw| {
            if (raw.len > options.filter_buffer.len * 3) return error.InvalidField;
            // URLSearchParams encoding is decoded after the query was split.
            var index: usize = 0;
            while (index < raw.len) : (index += 1) {
                if (options.filter_len == options.filter_buffer.len) return error.InvalidField;
                const byte = switch (raw[index]) {
                    '+' => ' ',
                    '%' => blk: {
                        if (index + 2 >= raw.len) return error.InvalidField;
                        const high = std.fmt.charToDigit(raw[index + 1], 16) catch return error.InvalidField;
                        const low = std.fmt.charToDigit(raw[index + 2], 16) catch return error.InvalidField;
                        index += 2;
                        break :blk high * 16 + low;
                    },
                    else => raw[index],
                };
                options.filter_buffer[options.filter_len] = byte;
                options.filter_len += 1;
            }
            if (options.filter_len != 0) try validateName(options.filter());
        }
        return options;
    }

    pub fn filter(self: *const ListOptions) []const u8 {
        return self.filter_buffer[0..self.filter_len];
    }
};

fn boundedInt(raw: []const u8, min: u32, max: u32) !u32 {
    if (raw.len == 0 or raw.len > 5) return error.InvalidField;
    for (raw) |byte| if (!std.ascii.isDigit(byte)) return error.InvalidField;
    const value = std.fmt.parseInt(u32, raw, 10) catch return error.InvalidField;
    if (value < min or value > max) return error.InvalidField;
    return value;
}

pub fn idFromPath(raw: []const u8) !i64 {
    if (raw.len == 0 or raw.len > 16) return error.InvalidField;
    for (raw) |byte| if (!std.ascii.isDigit(byte)) return error.InvalidField;
    const id = std.fmt.parseInt(i64, raw, 10) catch return error.InvalidField;
    if (id <= 0 or id > 9007199254740991) return error.InvalidField;
    return id;
}

pub fn validateName(name: []const u8) !void {
    if (name.len == 0 or name.len > 200 or std.mem.indexOfScalar(u8, name, 0) != null or !std.unicode.utf8ValidateSlice(name))
        return error.InvalidName;
}

pub fn fromRow(allocator: std.mem.Allocator, row: []const w.database.Value) !Item {
    if (row.len != 2 or row[0] != .text or row[1] != .text) return error.InvalidDatabaseRow;
    const id = idFromPath(row[0].text) catch return error.InvalidDatabaseRow;
    return .{ .id = id, .name = try allocator.dupe(u8, row[1].text) };
}
