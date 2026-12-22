const w = @import("kokow");

const Model = struct { value: []const u8 };
const Page = w.Template("{{ value | upper }}", Model);

test "compile-fail fixture is intentionally rejected" {
    _ = Page;
}
