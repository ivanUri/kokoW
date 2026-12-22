const kokow = @import("kokow");

const Page = kokow.web.template.StaticPage("<h1>{{ title }}</h1>");

test {
    _ = Page;
}
