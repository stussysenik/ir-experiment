import { test, expect, Page } from "@playwright/test";

// M2 acceptance: the DOM renderer runs the full meal-shamer flow. The runtime is
// app-agnostic; every behavior asserted here is driven purely by the IR document.

async function load(page: Page) {
  page.on("dialog", (d) => d.accept()); // the "I COOKED IT" alert
  await page.goto("index.html");
  await page.waitForFunction(() => (window as any).__ready === true);
  await expect(page.locator('[data-screen="week"]')).toBeVisible();
}

test("week board renders 7 day cards", async ({ page }) => {
  await load(page);
  await expect(page.locator(".sh-card")).toHaveCount(7);
});

test("shame bubble appears exactly for past, uncooked meals", async ({ page }) => {
  await load(page);
  // today=3 → Mon(m0) and Wed(m2) are past & uncooked; Tue(m1) past but cooked.
  await expect(page.locator(".sh-shame")).toHaveCount(2);
});

test("tapping a meal navigates to its detail", async ({ page }) => {
  await load(page);
  await page.locator(".sh-card").first().getByRole("button", { name: "Open" }).click();
  await expect(page.locator('[data-screen="detail"]')).toBeVisible();
  await expect(page.locator(".v-title")).toHaveText("Mushroom Risotto");
});

test("I COOKED IT toggles state; star appears on return, shame clears", async ({ page }) => {
  await load(page);
  const firstCard = page.locator(".sh-card").first();
  await expect(firstCard.locator(".sh-star")).toHaveCount(0); // m0 uncooked

  await firstCard.getByRole("button", { name: "Open" }).click();
  await page.getByRole("button", { name: "I COOKED IT" }).click();
  await page.getByRole("button", { name: "Back" }).click();

  await expect(page.locator('[data-screen="week"]')).toBeVisible();
  await expect(page.locator(".sh-card").first().locator(".sh-star")).toHaveCount(1);
  await expect(page.locator(".sh-shame")).toHaveCount(1); // only Wed(m2) remains
});

test("focused input keeps value and focus across per-keystroke re-renders", async ({ page }) => {
  await load(page);
  await page.locator(".sh-card").first().getByRole("button", { name: "Open" }).click();
  const note = page.locator(".ir-input");
  await note.click();
  // Every keystroke commits state → full re-render; the value must accumulate and the
  // input must stay focused (otherwise later keys would be dropped).
  await note.pressSequentially("extra butter");
  await expect(note).toHaveValue("extra butter");
  await expect(note).toBeFocused();
  // The note lives in state, so it survives navigation away and back.
  await page.getByRole("button", { name: "Back" }).click();
  await page.locator(".sh-card").first().getByRole("button", { name: "Open" }).click();
  await expect(page.locator(".ir-input")).toHaveValue("extra butter");
});

test("grocery list is derived from uncooked meals and updates after cooking", async ({ page }) => {
  await load(page);
  await page.getByRole("button", { name: "Grocery List" }).click();
  await expect(page.locator('[data-screen="grocery"]')).toBeVisible();

  // Aisles grouped; Arborio rice (m0, uncooked) is present; a cooked meal's item is not.
  const grocery = page.locator('[data-screen="grocery"]');
  await expect(grocery.locator(".sh-aisle-name")).toContainText([
    "Dry Goods",
    "Produce",
    "Dairy",
    "Butcher",
    "Beverages",
  ]);
  await expect(grocery.getByText("Arborio rice")).toBeVisible();
  await expect(grocery.getByText("Bucatini")).toHaveCount(0); // m1 is cooked

  // Cook m0, then confirm its ingredient drops out of the derived list.
  await page.getByRole("button", { name: "Back" }).click();
  await page.locator(".sh-card").first().getByRole("button", { name: "Open" }).click();
  await page.getByRole("button", { name: "I COOKED IT" }).click();
  await page.getByRole("button", { name: "Back" }).click();
  await page.getByRole("button", { name: "Grocery List" }).click();
  await expect(page.locator('[data-screen="grocery"]').getByText("Arborio rice")).toHaveCount(0);
});
