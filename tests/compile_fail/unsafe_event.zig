const w = @import("kokow");

const Model = struct { value: []const u8 };
const Page = w.Template("<button onclick=\"{{ value }}\">run</button>", Model);

test "compile-fail fixture is intentionally rejected" {
    _ = Page;
}
