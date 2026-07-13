import { test, expect, Page } from "@playwright/test";

// M7 acceptance — the claim the whole runtime rests on, as an executable check.
//
// Nothing here touches the UI. Each test calls `window.__runIntent(...)`, which is the same
// entry point a Siri phrase, a widget, or a background automation compiles down to, and then
// asserts the RENDERED app moved: the star appears, the derived grocery list recomputes, the
// screen navigates. No button is tapped in this file — that is the point of the file.

declare global {
  interface Window {
    __runIntent(id: string, args?: unknown): string;
  }
}

async function load(page: Page) {
  await page.goto("index.html");
  await page.waitForFunction(() => (window as any).__ready === true);
  await expect(page.locator('[data-screen="week"]')).toBeVisible();
}

const runIntent = (page: Page, id: string, args?: unknown) =>
  page.evaluate(([i, a]) => window.__runIntent(i as string, a), [id, args] as const);

test("markCooked from outside the UI: the star renders, the shame clears, no tap", async ({ page }) => {
  await load(page);
  const wed = page.locator(".sh-card").nth(2); // today=3 → Wed(m2) is past & uncooked
  await expect(wed.locator(".sh-star")).toHaveCount(0);
  await expect(page.locator(".sh-shame")).toHaveCount(2);

  const err = await runIntent(page, "markCooked", { mealIndex: 2 });
  expect(err).toBe("");

  await expect(wed.locator(".sh-star")).toHaveCount(1);
  await expect(page.locator(".sh-shame")).toHaveCount(1);
});

test("the derived grocery list recomputes off the same commit", async ({ page }) => {
  await load(page);
  await page.getByRole("button", { name: "Grocery List" }).click();
  await expect(page.locator('[data-screen="grocery"]')).toBeVisible();
  const eggs = page.getByText("Eggs", { exact: true });
  await expect(eggs).toHaveCount(1); // Wed's frittata is still owed

  expect(await runIntent(page, "markCooked", { mealIndex: 2 })).toBe("");

  // The intent wrote to state; `groceries` is derived, so the list the user is looking at
  // re-derives itself. Nothing in the renderer knows an intent exists.
  await expect(eggs).toHaveCount(0);
});

test("a typed param reaches the store; a param-less intent fires its effect", async ({ page }) => {
  await load(page);
  expect(await runIntent(page, "noteOnMeal", { mealIndex: 0, note: "extra butter" })).toBe("");
  await page.locator(".sh-card").first().getByRole("button", { name: "Open" }).click();
  await expect(page.locator(".ir-input")).toHaveValue("extra butter");

  expect(await runIntent(page, "openGroceryList")).toBe("");
  await expect(page.locator('[data-screen="grocery"]')).toBeVisible();
});

test("a bad call is refused with its pathed error, and the app does not move", async ({ page }) => {
  await load(page);
  const before = await page.locator(".sh-star").count();

  expect(await runIntent(page, "ghostIntent", {})).toContain("unknown intent");
  expect(await runIntent(page, "markCooked", {})).toContain("missing argument");
  expect(await runIntent(page, "markCooked", { mealIndex: "2" })).toContain("expected int");
  expect(await runIntent(page, "markCooked", { mealIndex: 2, extra: 1 })).toContain("extra argument");

  await expect(page.locator(".sh-star")).toHaveCount(before);
  await expect(page.locator(".sh-shame")).toHaveCount(2);
});
