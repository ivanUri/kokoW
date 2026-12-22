const std = @import("std");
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
            // KokoW routing has already decoded this value exactly once.
            // Copy the decoded bytes for the ListOptions lifetime; decoding
            // here would turn literal '%' and '+' into a second transformation.
            if (raw.len > options.filter_buffer.len) return error.InvalidField;
            @memcpy(options.filter_buffer[0..raw.len], raw);
            options.filter_len = raw.len;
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

test "list options consume already-decoded query values exactly once" {
    const options = try ListOptions.parse(.{
        .limit = "1",
        .offset = "2",
        .filter = "Koko + café 100%",
        .sort = "name_desc",
    });
    try std.testing.expectEqual(@as(u32, 1), options.limit);
    try std.testing.expectEqual(@as(u32, 2), options.offset);
    try std.testing.expectEqual(ListOptions.Sort.name_desc, options.sort);
    try std.testing.expectEqualStrings("Koko + café 100%", options.filter());
    try std.testing.expectError(error.InvalidName, ListOptions.parse(.{ .limit = null, .offset = null, .filter = "bad\x00", .sort = null }));
}
