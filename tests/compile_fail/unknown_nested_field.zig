const w = @import("kokow");

const Item = struct { label: []const u8 };
const Group = struct { items: []const Item };
const Model = struct { groups: []const Group };
const Page = w.Template("{% for group in groups %}{% for item in group.items %}{{ item.missing }}{% endfor %}{% endfor %}", Model);

test "compile-fail fixture is intentionally rejected" {
    _ = Page;
}
