const w = @import("kokow");

const Model = struct { value: []const u8 };
const Page = w.Template("<div data-value={{ value }}>value</div>", Model);

test "compile-fail fixture is intentionally rejected" {
    _ = Page;
}
