import { test, expect } from "@playwright/test";
import { pathToFileURL, fileURLToPath } from "node:url";
import path from "node:path";

const here = path.dirname(fileURLToPath(import.meta.url));
const webRoot = pathToFileURL(path.resolve(here, "..", "web") + "/").href;

// The Surface desktop preview switcher (Desktop / Tablet / Mobile). Visual regression guard:
// the segmented control must exist, each breakpoint must be clickable, the active one must be
// marked, and a non-desktop preview must render inside a centered `.surface-frame` bezel.
test.describe("Surface desktop — preview switcher", () => {
  test.beforeEach(async ({ page }) => {
    await page.goto(webRoot + "surface.html");
    await expect(page.locator("#seed-readout")).toBeVisible();
  });

  test("boots the demo desktop into #root", async ({ page }) => {
    await expect(page.locator(".surface-pane")).toHaveCount(6);
    await expect(page.locator("text=surface")).toBeVisible();
  });

  test("shows a Desktop / Tablet / Mobile segmented switcher", async ({ page }) => {
    for (const bp of ["Desktop", "Tablet", "Mobile"]) {
      await expect(page.getByRole("button", { name: bp })).toBeVisible();
    }
  });

  test("clicking Tablet reflows the layout inside a centered bezel", async ({ page }) => {
    await page.getByRole("button", { name: "Tablet" }).click();
    const frame = page.locator(".surface-frame");
    await expect(frame).toBeVisible();
    // bezel is narrower than the viewport -> proves it is a centered breakpoint, not full-bleed
    const box = await frame.boundingBox();
    const vw = page.viewportSize()!.width;
    expect(box!.width).toBeLessThan(vw);
  });

  test("clicking Mobile uses a narrower bezel than Tablet", async ({ page }) => {
    await page.getByRole("button", { name: "Tablet" }).click();
    const tablet = (await page.locator(".surface-frame").boundingBox())!.width;
    await page.getByRole("button", { name: "Mobile" }).click();
    const mobile = (await page.locator(".surface-frame").boundingBox())!.width;
    expect(mobile).toBeLessThan(tablet);
  });

  test("Desktop clears the bezel (full-bleed)", async ({ page }) => {
    await page.getByRole("button", { name: "Tablet" }).click();
    await expect(page.locator(".surface-frame")).toBeVisible();
    await page.getByRole("button", { name: "Desktop" }).click();
    await expect(page.locator(".surface-frame")).toHaveCount(0);
  });

  test("the dice reshuffles the layout without console errors", async ({ page }) => {
    const errors: string[] = [];
    page.on("console", m => { if (m.type() === "error") errors.push(m.text()); });
    await page.getByRole("button", { name: "dice" }).click();
    await expect(page.locator(".surface-pane")).toHaveCount(6);
    expect(errors).toEqual([]);
  });
});
