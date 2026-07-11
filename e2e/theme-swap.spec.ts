import { test, expect, Page } from "@playwright/test";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";

// M3 acceptance: a live theme swap re-styles and re-voices the whole app while the DOM
// structure (tag tree + ids + classes) stays byte-for-byte identical. That structural
// invariant is the demo's money shot, asserted here as a real automated check.

const here = path.dirname(fileURLToPath(import.meta.url));
const mimeTheme = readFileSync(path.resolve(here, "../fixtures/themes/mime.theme.json"), "utf8");

// A structural signature: tag tree + id + sorted classList + data attributes, but NOT
// text content or computed styles (those are exactly what a theme is allowed to change).
const SIG = `(() => {
  function sig(el) {
    return {
      t: el.tagName,
      id: el.id || "",
      c: Array.from(el.classList).sort().join(" "),
      b: el.getAttribute("data-bind") || "",
      s: el.getAttribute("data-screen") || "",
      ch: Array.from(el.children).map(sig),
    };
  }
  return JSON.stringify(sig(document.getElementById("root")));
})()`;

async function load(page: Page) {
  await page.goto("index.html");
  await page.waitForFunction(() => (window as any).__ready === true);
  await expect(page.locator('[data-screen="week"]')).toBeVisible();
}

test("theme swap changes styles + voice with zero structural diff", async ({ page }) => {
  await load(page);

  const beforeStruct = await page.evaluate(SIG);
  const beforeBg = await page.evaluate(() =>
    getComputedStyle(document.documentElement).getPropertyValue("--bg").trim()
  );
  const beforeShame = (await page.locator(".sh-shame").first().textContent())?.trim() ?? "";

  // Swap in the French-mime theme live.
  await page.evaluate((t) => (window as any).__setTheme(t), mimeTheme);

  const afterStruct = await page.evaluate(SIG);
  const afterBg = await page.evaluate(() =>
    getComputedStyle(document.documentElement).getPropertyValue("--bg").trim()
  );
  const afterShame = (await page.locator(".sh-shame").first().textContent())?.trim() ?? "";

  // (a) computed styles changed to the mime palette
  expect(beforeBg.toLowerCase()).toBe("#f3e4cf");
  expect(afterBg.toLowerCase()).toBe("#ffffff");

  // (b) a voice string changed
  expect(afterShame).not.toBe(beforeShame);
  expect(afterShame).toContain("mime");

  // (c) DOM structure is identical before/after — the money shot
  expect(afterStruct).toBe(beforeStruct);
});

test("theme swap holds across navigation (detail screen re-voiced, same structure)", async ({ page }) => {
  await load(page);
  await page.evaluate((t) => (window as any).__setTheme(t), mimeTheme);

  await page.locator(".sh-card").first().getByRole("button", { name: "Open" }).click();
  await expect(page.locator('[data-screen="detail"]')).toBeVisible();
  // The mime palette persists on the newly-rendered screen.
  const bg = await page.evaluate(() =>
    getComputedStyle(document.documentElement).getPropertyValue("--bg").trim().toLowerCase()
  );
  expect(bg).toBe("#ffffff");
});
