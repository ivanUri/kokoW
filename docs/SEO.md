# Native technical SEO

`kokow.web.seo` is transport-independent. Applications own a borrowed
`Metadata` registry and an explicit `Config.origin`; the renderer never reads
the request `Host` header. `Registry.init` rejects duplicate paths/titles,
missing metadata, unsafe canonical paths, and oversized registries.

```zig
const seo = kokow.web.seo;
const registry = try seo.Registry.init(.{ .origin = "https://example.test" }, entries);
const head = try seo.renderHead(allocator, registry, entry, production);
defer allocator.free(head);
```

Head output escapes HTML attributes and neutralizes HTML raw-text characters in
JSON-LD. `not_found` metadata emits only title, description, and `noindex`; it
does not invent a home-page canonical URL. Sitemap, RSS, robots, and llms
artifacts share the same registry, filter non-indexable entries, escape XML,
and enforce byte limits.

The module returns owned slices. The caller owns those slices and must keep
registry strings alive while rendering. For HTTP applications, pass generated
artifacts to `web.assets.Bundle`; that adapter supplies GET/HEAD behavior,
cache headers, ETags, and conditional 304 responses.

Run the native measurement with:

```sh
zig build seo-bench -Doptimize=ReleaseFast
```
