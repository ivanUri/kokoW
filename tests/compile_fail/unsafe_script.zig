const w = @import("kokow");

const Model = struct { value: []const u8 };
const Page = w.Template("<script>{{ value }}</script>", Model);

test "compile-fail fixture is intentionally rejected" {
    _ = Page;
}
