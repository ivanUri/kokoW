"""Optional end-to-end browser test on the real server, using Playwright.

Install Playwright separately; set CHROMIUM_PATH to use a system Chromium.
"""
import os
from playwright.sync_api import sync_playwright, expect
from smoke import server

with server() as port, sync_playwright() as playwright:
    browser = playwright.chromium.launch(executable_path=os.environ.get("CHROMIUM_PATH"))
    page = browser.new_page(viewport={"width": 1280, "height": 900})
    errors = []
    page.on("pageerror", lambda error: errors.append(str(error)))
    page.goto(f"http://127.0.0.1:{port}")
    expect(page.locator("#connection")).to_have_text("Server connected")
    expect(page.locator("#empty")).to_be_visible()

    def add(title):
        page.get_by_label("New task").fill(title)
        page.get_by_role("button", name="+ Add task").click()
        expect(page.get_by_text(title, exact=True)).to_be_visible()

    add("Read KokoW docs")
    add("Build first Zig app")
    add("<b>Plain text</b>")
    expect(page.locator("#total")).to_have_text("3")
    expect(page.locator(".task-title b")).to_have_count(0)

    page.get_by_role("button", name="Mark Read KokoW docs completed").click()
    expect(page.locator("#completed")).to_have_text("1")
    page.get_by_role("button", name="Completed", exact=True).click()
    expect(page.locator(".task")).to_have_count(1)
    page.get_by_role("button", name="Active", exact=True).click()
    expect(page.locator(".task")).to_have_count(2)
    page.get_by_role("button", name="All", exact=True).click()
    page.reload()
    expect(page.locator("#total")).to_have_text("3")
    expect(page.locator("#completed")).to_have_text("1")
    page.get_by_role("button", name="Delete <b>Plain text</b>").click()
    expect(page.locator("#total")).to_have_text("2")
    page.get_by_role("button", name="Mark Read KokoW docs active").click()
    expect(page.locator("#completed")).to_have_text("0")

    for width in (1280, 375):
        page.set_viewport_size({"width": width, "height": 900})
        assert page.evaluate("document.documentElement.scrollWidth <= innerWidth"), f"Horizontal overflow at {width}px"
        expect(page.get_by_role("button", name="+ Add task")).to_be_visible()
    page.get_by_role("button", name="Delete Read KokoW docs").click()
    page.get_by_role("button", name="Delete Build first Zig app").click()
    expect(page.locator("#empty")).to_be_visible()
    assert not errors, errors
    browser.close()
    print("Browser E2E: create, complete, filter, reload, reopen, delete, XSS text, desktop/mobile PASS")
