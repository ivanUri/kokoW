/** Optional real-browser E2E. Install the pinned tooling and Chromium first. */
import assert from "node:assert/strict";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";
import { executable, withServer } from "../../scripts/loopback.ts";

const binary = executable(fileURLToPath(new URL(".", import.meta.url)), "taskboard");
await withServer(binary, async (_request, port) => {
  const browser = await chromium.launch({ executablePath: process.env.CHROMIUM_PATH });
  try {
    const page = await browser.newPage({ viewport: { width: 1280, height: 900 } });
    const errors: string[] = [];
    page.on("pageerror", error => errors.push(error.message));
    await page.goto(`http://127.0.0.1:${port}`);
    const text = async (selector: string, expected: string) => {
      await page.waitForFunction(({ selector, expected }) =>
        document.querySelector(selector)?.textContent === expected, { selector, expected });
    };
    const count = async (selector: string, expected: number) => {
      await page.waitForFunction(({ selector, expected }) =>
        document.querySelectorAll(selector).length === expected, { selector, expected });
    };
    await text("#connection", "Server connected");
    await page.locator("#empty").waitFor({ state: "visible" });
    async function add(title: string): Promise<void> {
      await page.getByLabel("New task").fill(title);
      await page.getByRole("button", { name: "+ Add task" }).click();
      await page.getByText(title, { exact: true }).waitFor({ state: "visible" });
    }
    const button = (name: string) => page.getByRole("button", { name, exact: true });
    await add("Read KokoW docs");
    await add("Build first Zig app");
    await add("<b>Plain text</b>");
    await text("#total", "3");
    await count(".task-title b", 0);

    await button("Mark Read KokoW docs completed").click();
    await text("#completed", "1");
    await button("Completed").click();
    await count(".task", 1);
    await button("Active").click();
    await count(".task", 2);
    await button("All").click();
    await page.reload();
    await text("#total", "3");
    await text("#completed", "1");
    await button("Delete <b>Plain text</b>").click();
    await text("#total", "2");
    await button("Mark Read KokoW docs active").click();
    await text("#completed", "0");

    for (const width of [1280, 375]) {
      await page.setViewportSize({ width, height: 900 });
      assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), `Horizontal overflow at ${width}px`);
      await button("+ Add task").waitFor({ state: "visible" });
    }
    await button("Delete Read KokoW docs").click();
    await button("Delete Build first Zig app").click();
    await page.locator("#empty").waitFor({ state: "visible" });
    assert.deepEqual(errors, []);
    console.log("Browser E2E: create, complete, filter, reload, reopen, delete, XSS text, desktop/mobile PASS");
  } finally {
    await browser.close();
  }
});
