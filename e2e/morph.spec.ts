import { test, expect, Page } from "@playwright/test";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";

// M5 acceptance (c): a second generation MORPHS the running app — new structure/theme —
// while carrying overlapping state forward. Cook a meal, then remount a structurally
// different IR that still has a `meals` key: the cooked value survives, and a key that
// exists only in the new IR initializes from it. This state-preserving morph is M5's
// money shot, asserted here as a real automated check via window.__remountIR.

const here = path.dirname(fileURLToPath(import.meta.url));
const morphIr = readFileSync(path.resolve(here, "../fixtures/morph.ir.json"), "utf8");

async function load(page: Page) {
  page.on("dialog", (d) => d.accept()); // the "I COOKED IT" alert
  await page.goto("index.html");
  await page.waitForFunction(() => (window as any).__ready === true);
  await expect(page.locator('[data-screen="week"]')).toBeVisible();
}

test("__remountIR morphs structure while carrying overlapping state forward", async ({ page }) => {
  await load(page);

  // Cook m0 through the UI (open → I COOKED IT → back); m1 is already cooked in the fixture.
  await page.locator(".sh-card").first().getByRole("button", { name: "Open" }).click();
  await page.getByRole("button", { name: "I COOKED IT" }).click();
  await page.getByRole("button", { name: "Back" }).click();
  await expect(page.locator(".sh-card").first().locator(".sh-star")).toHaveCount(1);

  // Second prompt → a structurally different app that still binds `meals`.
  await page.evaluate((ir) => (window as any).__remountIR(ir), morphIr);
  await expect(page.locator('[data-screen="main"]')).toBeVisible();

  // A key that exists only in the NEW IR initialises from it.
  await expect(page.locator(".v-title")).toHaveText("Weekly Checklist");

  // Carried state, not a reset: all 7 meals render (a reset would show the new IR's empty
  // `meals`), the first meal (m0) is still cooked, and exactly the three cooked meals
  // (m0 just cooked + m1 + m6 pre-cooked) show as done while the other four stay raw.
  await expect(page.locator(".ir-list .sh-row")).toHaveCount(7);
  await expect(page.locator(".ir-list .sh-row").first().locator(".sh-done")).toHaveCount(1);
  await expect(page.locator(".ir-list .sh-done")).toHaveCount(3);
  await expect(page.locator(".ir-list .sh-todo")).toHaveCount(4);
});
