const w = @import("kokow");

const Model = struct { href: w.SafeUrl };
const Page = w.Template("<a href=\"/prefix/{{ href }}\">link</a>", Model);

test "compile-fail fixture is intentionally rejected" {
    _ = Page;
}
