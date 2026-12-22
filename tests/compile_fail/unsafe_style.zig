const w = @import("kokow");

const Model = struct { value: []const u8 };
const Page = w.Template("<style>{{ value }}</style>", Model);

test "compile-fail fixture is intentionally rejected" {
    _ = Page;
}
