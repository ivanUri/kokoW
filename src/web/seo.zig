//! Native technical SEO primitives.
//!
//! This module owns no sockets, requests, routes, or application state. It
//! renders from an application-owned metadata registry and returns owned byte
//! slices. An application may use those slices with any transport, including
//! `web.assets.Bundle` for GET/HEAD, ETag, and conditional responses.
const std = @import("std");

pub const Kind = enum { website, collection, article, documentation, project, not_found };

pub const Metadata = struct {
    /// Origin-form path only. Query strings, fragments, and trailing slashes
    /// are rejected so one document has one canonical URL.
    path: []const u8,
    title: []const u8,
    description: []const u8,
    indexable: bool = true,
    kind: Kind = .website,
    published_at: ?[]const u8 = null,
    modified_at: ?[]const u8 = null,
    author: ?[]const u8 = null,
    section: ?[]const u8 = null,
    repository: ?[]const u8 = null,
};

pub const Config = struct {
    /// Explicit deployment configuration. Never derive this from Host.
    origin: []const u8,
    site_name: []const u8 = "Koko",
    locale: []const u8 = "en_US",
    image_path: []const u8 = "/opengraph-image",
    feed_path: []const u8 = "/feed.xml",
    sitemap_path: []const u8 = "/sitemap.xml",
    feed_title: []const u8 = "Engineering Notes",
    feed_description: []const u8 = "Published engineering notes",
    max_entries: usize = 50_000,
    max_head_bytes: usize = 1 * 1024 * 1024,
    max_sitemap_bytes: usize = 4 * 1024 * 1024,
    max_feed_bytes: usize = 4 * 1024 * 1024,
    max_llms_bytes: usize = 4 * 1024 * 1024,

    pub fn validate(self: Config) !void {
        if (self.origin.len < 8 or self.origin[self.origin.len - 1] == '/') return error.InvalidOrigin;
        if (!std.mem.startsWith(u8, self.origin, "https://") and
            !std.mem.startsWith(u8, self.origin, "http://")) return error.InvalidOrigin;
        const authority = self.origin[std.mem.indexOf(u8, self.origin, "://").? + 3 ..];
        if (authority.len == 0 or std.mem.indexOfAny(u8, authority, "/?#@\\ \t\r\n") != null) return error.InvalidOrigin;
        for (self.origin) |byte| if (byte < 0x20 or byte == 0x7f or byte == '"' or byte == '\'') return error.InvalidOrigin;
        if (self.site_name.len == 0 or self.locale.len == 0) return error.InvalidConfig;
        if (self.max_entries == 0 or self.max_head_bytes == 0 or self.max_sitemap_bytes == 0 or self.max_feed_bytes == 0 or self.max_llms_bytes == 0)
            return error.InvalidConfig;
        try validatePath(self.image_path);
        try validatePath(self.feed_path);
        try validatePath(self.sitemap_path);
    }
};

pub const Registry = struct {
    config: Config,
    entries: []const Metadata,

    /// Entries and all their strings are borrowed. The owner must keep them
    /// alive for every registry lookup/render operation.
    pub fn init(config: Config, entries: []const Metadata) !Registry {
        try config.validate();
        if (entries.len > config.max_entries) return error.TooManyEntries;
        for (entries, 0..) |entry, i| {
            try validateMetadata(entry);
            for (entries[0..i]) |previous| {
                if (std.mem.eql(u8, previous.path, entry.path)) return error.DuplicatePath;
                if (std.mem.eql(u8, previous.title, entry.title)) return error.DuplicateTitle;
            }
        }
        return .{ .config = config, .entries = entries };
    }

    pub fn lookup(self: Registry, path: []const u8) ?Metadata {
        for (self.entries) |entry| if (std.mem.eql(u8, entry.path, path)) return entry;
        return null;
    }
};

pub fn validatePath(path: []const u8) !void {
    if (path.len == 0 or path[0] != '/' or (path.len > 1 and path[path.len - 1] == '/') or
        std.mem.indexOfAny(u8, path, "?#\\") != null) return error.InvalidCanonicalPath;
    if (std.mem.eql(u8, path, "/")) return;
    var segments = std.mem.splitScalar(u8, path[1..], '/');
    while (segments.next()) |segment| {
        if (segment.len == 0 or std.mem.eql(u8, segment, ".") or std.mem.eql(u8, segment, "..")) return error.InvalidCanonicalPath;
        var i: usize = 0;
        while (i < segment.len) : (i += 1) {
            const byte = segment[i];
            if (byte == '%') {
                if (i + 2 >= segment.len or !isHex(segment[i + 1]) or !isHex(segment[i + 2])) return error.InvalidCanonicalPath;
                i += 2;
            } else if (!(std.ascii.isAlphanumeric(byte) or std.mem.indexOfScalar(u8, "-._~", byte) != null or byte >= 0x80)) {
                return error.InvalidCanonicalPath;
            }
        }
    }
}

fn validateMetadata(entry: Metadata) !void {
    try validatePath(entry.path);
    if (entry.title.len == 0 or entry.description.len == 0) return error.MissingMetadata;
    if (entry.kind == .article and (entry.published_at == null or entry.author == null)) return error.MissingArticleMetadata;
}

fn isHex(byte: u8) bool {
    return std.ascii.isDigit(byte) or (byte >= 'a' and byte <= 'f') or (byte >= 'A' and byte <= 'F');
}

const Buffer = struct {
    allocator: std.mem.Allocator,
    max_bytes: usize,
    bytes: std.ArrayList(u8) = .empty,

    fn deinit(self: *Buffer) void {
        self.bytes.deinit(self.allocator);
    }
    fn add(self: *Buffer, text: []const u8) !void {
        if (text.len > self.max_bytes -| self.bytes.items.len) return error.OutputTooLarge;
        try self.bytes.appendSlice(self.allocator, text);
    }
    fn take(self: *Buffer) ![]u8 {
        return self.bytes.toOwnedSlice(self.allocator);
    }
    fn html(self: *Buffer, value: []const u8) !void {
        var start: usize = 0;
        for (value, 0..) |byte, i| {
            const replacement: ?[]const u8 = switch (byte) {
                '&' => "&amp;",
                '<' => "&lt;",
                '>' => "&gt;",
                '"' => "&quot;",
                '\'' => "&#39;",
                else => null,
            };
            if (replacement) |escaped| {
                try self.add(value[start..i]);
                try self.add(escaped);
                start = i + 1;
            }
        }
        try self.add(value[start..]);
    }
    fn xml(self: *Buffer, value: []const u8) !void {
        var start: usize = 0;
        for (value, 0..) |byte, i| {
            if (byte == 0 or (byte >= 1 and byte <= 8) or byte == 11 or byte == 12 or (byte >= 14 and byte <= 31)) return error.InvalidXmlCharacter;
            const replacement: ?[]const u8 = switch (byte) {
                '&' => "&amp;",
                '<' => "&lt;",
                '>' => "&gt;",
                '"' => "&quot;",
                '\'' => "&apos;",
                else => null,
            };
            if (replacement) |escaped| {
                try self.add(value[start..i]);
                try self.add(escaped);
                start = i + 1;
            }
        }
        try self.add(value[start..]);
    }
};

fn appendMeta(out: *Buffer, attr: []const u8, key: []const u8, value: []const u8) !void {
    try out.add("<meta ");
    try out.add(attr);
    try out.add("=\"");
    try out.html(key);
    try out.add("\" content=\"");
    try out.html(value);
    try out.add("\">\n");
}

fn appendJsonLd(out: *Buffer, value: anytype) !void {
    const serialized = try std.json.Stringify.valueAlloc(out.allocator, value, .{ .emit_null_optional_fields = false });
    defer out.allocator.free(serialized);
    try out.add("<script type=\"application/ld+json\">");
    var start: usize = 0;
    for (serialized, 0..) |byte, i| {
        const replacement: ?[]const u8 = switch (byte) {
            '<' => "\\u003c",
            '>' => "\\u003e",
            '&' => "\\u0026",
            else => null,
        };
        if (replacement) |escaped| {
            try out.add(serialized[start..i]);
            try out.add(escaped);
            start = i + 1;
        }
    }
    try out.add(serialized[start..]);
    try out.add("</script>\n");
}

const Publisher = struct { @"@type": []const u8 = "Organization", name: []const u8, url: []const u8 };
const Byline = struct { @"@type": []const u8 = "Person", name: []const u8 };
const PageId = struct { @"@type": []const u8 = "WebPage", @"@id": []const u8 };
const Schema = struct {
    @"@context": []const u8 = "https://schema.org",
    @"@type": []const u8,
    url: []const u8,
    name: []const u8,
    description: []const u8,
    inLanguage: []const u8,
    publisher: Publisher,
    image: []const u8,
    headline: ?[]const u8 = null,
    mainEntityOfPage: ?PageId = null,
    datePublished: ?[]const u8 = null,
    dateModified: ?[]const u8 = null,
    author: ?Byline = null,
    articleSection: ?[]const u8 = null,
    codeRepository: ?[]const u8 = null,
};

pub fn renderHead(allocator: std.mem.Allocator, registry: Registry, meta: Metadata, production: bool) ![]u8 {
    try registry.config.validate();
    if (meta.kind == .not_found) {
        if (meta.title.len == 0 or meta.description.len == 0) return error.MissingMetadata;
    } else {
        try validateMetadata(meta);
    }
    var out: Buffer = .{ .allocator = allocator, .max_bytes = registry.config.max_head_bytes };
    errdefer out.deinit();
    const indexable = production and meta.indexable and meta.kind != .not_found;
    try out.add("<title>");
    try out.html(meta.title);
    try out.add("</title>\n");
    try appendMeta(&out, "name", "description", meta.description);
    try appendMeta(&out, "name", "robots", if (indexable) "index, follow" else "noindex, nofollow");
    if (meta.kind == .not_found) return out.take();

    const url = try std.fmt.allocPrint(allocator, "{s}{s}", .{ registry.config.origin, meta.path });
    defer allocator.free(url);
    const image = try std.fmt.allocPrint(allocator, "{s}{s}", .{ registry.config.origin, registry.config.image_path });
    defer allocator.free(image);
    try out.add("<link rel=\"canonical\" href=\"");
    try out.html(url);
    try out.add("\">\n");
    try appendMeta(&out, "property", "og:type", if (meta.kind == .article) "article" else "website");
    try appendMeta(&out, "property", "og:site_name", registry.config.site_name);
    try appendMeta(&out, "property", "og:locale", registry.config.locale);
    try appendMeta(&out, "property", "og:title", meta.title);
    try appendMeta(&out, "property", "og:description", meta.description);
    try appendMeta(&out, "property", "og:url", url);
    try appendMeta(&out, "property", "og:image", image);
    try appendMeta(&out, "name", "twitter:card", "summary_large_image");
    try appendMeta(&out, "name", "twitter:title", meta.title);
    try appendMeta(&out, "name", "twitter:description", meta.description);
    try appendMeta(&out, "name", "twitter:image", image);
    if (meta.kind == .article) {
        if (meta.published_at) |date| try appendMeta(&out, "property", "article:published_time", date);
        if (meta.modified_at) |date| try appendMeta(&out, "property", "article:modified_time", date);
        if (meta.section) |section| try appendMeta(&out, "property", "article:section", section);
        if (meta.author) |author| try appendMeta(&out, "name", "author", author);
    }
    const schema = Schema{
        .@"@type" = if (meta.kind == .article) "Article" else "WebPage",
        .url = url,
        .name = meta.title,
        .description = meta.description,
        .inLanguage = registry.config.locale,
        .publisher = .{ .name = registry.config.site_name, .url = registry.config.origin },
        .image = image,
        .headline = if (meta.kind == .article) meta.title else null,
        .mainEntityOfPage = .{ .@"@id" = url },
        .datePublished = if (meta.kind == .article) meta.published_at else null,
        .dateModified = if (meta.kind == .article) meta.modified_at else null,
        .author = if (meta.author) |author| .{ .name = author } else null,
        .articleSection = meta.section,
        .codeRepository = meta.repository,
    };
    try appendJsonLd(&out, schema);
    return out.take();
}

fn lastModified(entry: Metadata) ?[]const u8 {
    if (entry.modified_at) |value| if (parseDay(value) != null) return value[0..10];
    if (entry.published_at) |value| if (parseDay(value) != null) return value[0..10];
    return null;
}

pub fn sitemap(allocator: std.mem.Allocator, registry: Registry, production: bool) ![]u8 {
    var out: Buffer = .{ .allocator = allocator, .max_bytes = registry.config.max_sitemap_bytes };
    defer out.deinit();
    try out.add("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<urlset xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\">\n");
    if (production) for (registry.entries) |entry| if (entry.indexable) {
        try out.add("  <url><loc>");
        try out.xml(registry.config.origin);
        try out.xml(entry.path);
        try out.add("</loc>");
        if (lastModified(entry)) |date| {
            try out.add("<lastmod>");
            try out.xml(date);
            try out.add("</lastmod>");
        }
        try out.add("</url>\n");
    };
    try out.add("</urlset>\n");
    return out.take();
}

pub fn robots(allocator: std.mem.Allocator, registry: Registry, production: bool) ![]u8 {
    var out: Buffer = .{ .allocator = allocator, .max_bytes = 16 * 1024 };
    defer out.deinit();
    try out.add("User-agent: *\nAllow: /\nDisallow: /api/\nDisallow: /health\n");
    if (production) {
        try out.add("\nSitemap: ");
        try out.xml(registry.config.origin);
        try out.xml(registry.config.sitemap_path);
        try out.add("\n");
    }
    return out.take();
}

fn publishedPost(entry: Metadata) bool {
    return entry.indexable and entry.kind == .article and entry.published_at != null and rssDateValid(entry.published_at.?);
}

pub fn feed(allocator: std.mem.Allocator, registry: Registry) ![]u8 {
    var out: Buffer = .{ .allocator = allocator, .max_bytes = registry.config.max_feed_bytes };
    defer out.deinit();
    try out.add("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<rss version=\"2.0\" xmlns:atom=\"http://www.w3.org/2005/Atom\">\n<channel>\n<title>");
    try out.xml(registry.config.site_name);
    try out.add(" ");
    try out.xml(registry.config.feed_title);
    try out.add("</title>\n<link>");
    try out.xml(registry.config.origin);
    try out.xml("/blog</link>\n<description>");
    try out.xml(registry.config.feed_description);
    try out.add("</description>\n<language>en</language>\n<atom:link href=\"");
    try out.xml(registry.config.origin);
    try out.xml(registry.config.feed_path);
    try out.add("\" rel=\"self\" type=\"application/rss+xml\"/>\n");
    var articles = try allocator.alloc(Metadata, registry.entries.len);
    defer allocator.free(articles);
    var count: usize = 0;
    for (registry.entries) |entry| if (publishedPost(entry)) {
        articles[count] = entry;
        count += 1;
    };
    for (1..@max(count, 1)) |i| {
        const article = articles[i];
        var j = i;
        while (j > 0 and std.mem.order(u8, articles[j - 1].published_at.?, article.published_at.?) == .lt) : (j -= 1) articles[j] = articles[j - 1];
        articles[j] = article;
    }
    for (articles[0..count]) |entry| {
        try out.add("<item>\n<title>");
        try out.xml(entry.title);
        try out.add("</title>\n<link>");
        try out.xml(registry.config.origin);
        try out.xml(entry.path);
        try out.add("</link>\n<guid>");
        try out.xml(registry.config.origin);
        try out.xml(entry.path);
        try out.add("</guid>\n<description>");
        try out.xml(entry.description);
        try out.add("</description>\n<pubDate>");
        var date: [64]u8 = undefined;
        try out.xml(rssDate(entry.published_at.?, &date).?);
        try out.add("</pubDate>\n</item>\n");
    }
    try out.add("</channel>\n</rss>\n");
    return out.take();
}

pub fn llms(allocator: std.mem.Allocator, registry: Registry) ![]u8 {
    var out: Buffer = .{ .allocator = allocator, .max_bytes = registry.config.max_llms_bytes };
    defer out.deinit();
    try out.add("# ");
    try out.add(registry.config.site_name);
    try out.add("\n\n## Pages\n\n");
    for (registry.entries) |entry| if (entry.indexable) {
        try out.add("- [");
        try markdown(&out, entry.title, true);
        try out.add("](");
        try out.add(registry.config.origin);
        try out.add(entry.path);
        try out.add("): ");
        try markdown(&out, entry.description, false);
        try out.add("\n");
    };
    return out.take();
}

fn markdown(out: *Buffer, value: []const u8, label: bool) !void {
    for (value) |byte| switch (byte) {
        '\r', '\n', '\t' => try out.add(" "),
        '\\', '[', ']' => {
            if (label) try out.add("\\");
            try out.bytes.append(out.allocator, byte);
        },
        else => try out.bytes.append(out.allocator, byte),
    };
}

const Day = struct { year: u32, month: u8, day: u8 };
fn parseDay(value: []const u8) ?Day {
    if (value.len < 10 or value[4] != '-' or value[7] != '-') return null;
    const year = std.fmt.parseInt(u32, value[0..4], 10) catch return null;
    const month = std.fmt.parseInt(u8, value[5..7], 10) catch return null;
    const day = std.fmt.parseInt(u8, value[8..10], 10) catch return null;
    if (year == 0 or month == 0 or month > 12 or day == 0) return null;
    const days = [_]u8{ 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 };
    const leap = year % 4 == 0 and (year % 100 != 0 or year % 400 == 0);
    const max = if (month == 2 and leap) 29 else days[month - 1];
    return if (day <= max) .{ .year = year, .month = month, .day = day } else null;
}

fn rssDateValid(value: []const u8) bool {
    var buffer: [64]u8 = undefined;
    return rssDate(value, &buffer) != null;
}
fn rssDate(value: []const u8, buffer: []u8) ?[]const u8 {
    const date = parseDay(value) orelse return null;
    if (value.len < 20 or value[10] != 'T' or value[13] != ':' or value[16] != ':' or value[value.len - 1] != 'Z') return null;
    const hour = std.fmt.parseInt(u8, value[11..13], 10) catch return null;
    const minute = std.fmt.parseInt(u8, value[14..16], 10) catch return null;
    const second = std.fmt.parseInt(u8, value[17..19], 10) catch return null;
    if (hour > 23 or minute > 59 or second > 59) return null;
    if (value.len > 20 and (value[19] != '.' or value.len < 22)) return null;
    const months = [_][]const u8{ "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" };
    const weekdays = [_][]const u8{ "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" };
    const offsets = [_]u32{ 0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4 };
    const year = if (date.month < 3) date.year - 1 else date.year;
    const weekday = (year + year / 4 - year / 100 + year / 400 + offsets[date.month - 1] + date.day) % 7;
    return std.fmt.bufPrint(buffer, "{s}, {d:0>2} {s} {d:0>4} {d:0>2}:{d:0>2}:{d:0>2} +0000", .{ weekdays[weekday], date.day, months[date.month - 1], date.year, hour, minute, second }) catch null;
}

test "SEO registry rejects unsafe canonical metadata" {
    const config = Config{ .origin = "https://example.test" };
    try std.testing.expectError(error.InvalidCanonicalPath, Registry.init(config, &.{.{ .path = "/docs/", .title = "Docs", .description = "Docs" }}));
    try std.testing.expectError(error.DuplicatePath, Registry.init(config, &.{ .{ .path = "/", .title = "A", .description = "A" }, .{ .path = "/", .title = "B", .description = "B" } }));
    try std.testing.expectError(error.MissingArticleMetadata, Registry.init(config, &.{.{ .path = "/post", .title = "Post", .description = "Post", .kind = .article }}));
}

test "SEO head escapes HTML and JSON raw text without request host" {
    const config = Config{ .origin = "https://canonical.test" };
    const entry = Metadata{ .path = "/safe", .title = "<x>", .description = "a & b </script>", .repository = "https://github.com/example/repo" };
    const registry = try Registry.init(config, &.{entry});
    const head = try renderHead(std.testing.allocator, registry, entry, true);
    defer std.testing.allocator.free(head);
    try std.testing.expect(std.mem.indexOf(u8, head, "https://canonical.test/safe") != null);
    try std.testing.expect(std.mem.indexOf(u8, head, "&lt;x&gt;") != null);
    try std.testing.expect(std.mem.indexOf(u8, head, "</script>") == null or std.mem.count(u8, head, "</script>") == 1);
    try std.testing.expect(std.mem.indexOf(u8, head, "canonical.test") != null);
}

test "SEO 404 output is noncanonical and rejects poisoned origins" {
    try std.testing.expectError(error.InvalidOrigin, (Config{ .origin = "https://attacker.test/path" }).validate());
    const config = Config{ .origin = "https://canonical.test" };
    const registry = try Registry.init(config, &.{});
    const head = try renderHead(std.testing.allocator, registry, .{ .path = "", .title = "Missing", .description = "Missing", .kind = .not_found }, true);
    defer std.testing.allocator.free(head);
    try std.testing.expect(std.mem.indexOf(u8, head, "canonical") == null);
    try std.testing.expect(std.mem.indexOf(u8, head, "noindex, nofollow") != null);
}

test "SEO discovery filters noindex pages and validates XML" {
    const config = Config{ .origin = "https://canonical.test" };
    const entries = [_]Metadata{
        .{ .path = "/", .title = "Home", .description = "Home" },
        .{ .path = "/private", .title = "Private", .description = "Private", .indexable = false },
        .{ .path = "/post", .title = "Post", .description = "Post", .kind = .article, .published_at = "2026-06-30T04:37:58Z", .author = "Koko" },
    };
    const registry = try Registry.init(config, &entries);
    const map = try sitemap(std.testing.allocator, registry, true);
    defer std.testing.allocator.free(map);
    const rss = try feed(std.testing.allocator, registry);
    defer std.testing.allocator.free(rss);
    const bot = try robots(std.testing.allocator, registry, true);
    defer std.testing.allocator.free(bot);
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, map, "<loc>"));
    try std.testing.expect(std.mem.indexOf(u8, map, "/private") == null);
    try std.testing.expect(std.mem.indexOf(u8, rss, "<item>") != null);
    try std.testing.expect(std.mem.indexOf(u8, bot, "Sitemap: https://canonical.test/sitemap.xml") != null);
}
