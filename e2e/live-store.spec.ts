import { test, expect, Page } from "@playwright/test";

// M8 acceptance, renderer half — the store is no longer *in* the page.
//
// The page is now a PROJECTION of a shared file (SPEC §3.8). Two directions have to hold, and
// this file drives both without a webview, using the same `window.__intents` spy M6.d used:
//
//   inbound  — the host hands us an authoritative snapshot (`__applyState`) because some other
//              process wrote the file. The app must redraw: star, derived groceries, screen.
//   outbound — a tap commits locally and OFFERS its state back (`persist`), tagged with the rev
//              it was based on, so the host can compare-and-swap it.
//
// The end of that outbound wire is a real file on disk, and a real Siri call at the other end
// of it; both are proven natively in `tests/test_store.nim` and `scripts/m8.sh`. What is proven
// *here* is that the rendered app obeys the file.

type Intent = { cmd: string; appId?: string; rev?: number; screen?: string; state?: any; ir?: string; mode?: string };

declare global {
  interface Window {
    __intents: Intent[];
    __applyState(snapshot: string | object): void;
    __applyRev(rev: number): void;
  }
}

async function load(page: Page) {
  await page.goto("index.html");
  await page.waitForFunction(() => (window as any).__ready === true);
  await expect(page.locator('[data-screen="week"]')).toBeVisible();
}

const intents = (page: Page) => page.evaluate(() => window.__intents ?? []);
const lastOf = (list: Intent[], cmd: string) => [...list].reverse().find((i) => i.cmd === cmd);

/** The state the page booted with — the host learns it from the `install` intent. */
async function bootState(page: Page) {
  const install = lastOf(await intents(page), "install");
  expect(install, "the page must announce its app to the host on mount").toBeTruthy();
  return install!.state;
}

const applySnapshot = (page: Page, snap: object) =>
  page.evaluate((s) => window.__applyState(s), snap);

test("on mount the page installs its app: the capability surface follows the head version", async ({ page }) => {
  await load(page);
  const install = lastOf(await intents(page), "install");

  expect(install!.mode).toBe("boot");
  expect(install!.appId).toBe("meal-shamer");
  expect(install!.screen).toBe("week");
  // It carries the document itself, so the host can write `app.ir.json` — which is what makes
  // the intents an assistant can call always be *this* version's, not the one it launched with.
  expect(JSON.parse(install!.ir!).intents.markCooked).toBeTruthy();
  expect(install!.state.meals[2].cooked).toBe(false);
});

test("an external write to the shared store moves the rendered app — no tap, no intent call", async ({ page }) => {
  await load(page);
  const wed = page.locator(".sh-card").nth(2);
  await expect(wed.locator(".sh-star")).toHaveCount(0);
  await expect(page.locator(".sh-shame")).toHaveCount(2);

  // Exactly what the shell's watcher pushes when another process (Siri, a widget, `irstore`)
  // has committed to the file. The page never learns who wrote it.
  const state = await bootState(page);
  state.meals[2].cooked = true;
  await applySnapshot(page, { rev: 7, screen: "week", state });

  await expect(wed.locator(".sh-star")).toHaveCount(1);
  await expect(page.locator(".sh-shame")).toHaveCount(1);
});

test("derived collections recompute off the applied state — the projection cannot drift", async ({ page }) => {
  await load(page);
  await page.getByRole("button", { name: "Grocery List" }).click();
  const eggs = page.getByText("Eggs", { exact: true });
  await expect(eggs).toHaveCount(1);

  const state = await bootState(page);
  state.meals[2].cooked = true;
  await applySnapshot(page, { rev: 3, screen: "grocery", state });

  // `applyState` commits through the SAME signal a tap raises, so `groceries` re-derives.
  // If it had merely re-rendered, this list would still be asking for eggs.
  await expect(eggs).toHaveCount(0);
});

test("screen is part of the snapshot: 'open my grocery list' from another process lands", async ({ page }) => {
  await load(page);
  await expect(page.locator('[data-screen="week"]')).toBeVisible();

  const state = await bootState(page);
  await applySnapshot(page, { rev: 2, screen: "grocery", state });

  // Without this, an intent whose only action is `navigate` would be a no-op across a process
  // boundary — a capability that compiles, installs, is offered by Siri, and does nothing.
  await expect(page.locator('[data-screen="grocery"]')).toBeVisible();
});

test("a tap offers its state to the store, tagged with the rev it was based on", async ({ page }) => {
  await load(page);
  await page.locator(".sh-card").nth(2).getByRole("button", { name: "Open" }).click();
  await page.getByRole("button", { name: "I COOKED IT" }).click();

  const persist = lastOf(await intents(page), "persist");
  expect(persist, "a commit must be offered to the shared store").toBeTruthy();
  expect(persist!.appId).toBe("meal-shamer");
  expect(persist!.rev).toBe(0); // the base for the host's compare-and-swap
  expect(persist!.state.meals[2].cooked).toBe(true);
});

test("__applyRev re-bases the next write, and applying inbound state does not echo back out", async ({ page }) => {
  await load(page);

  // The host accepted a write and told us where it landed.
  await page.evaluate(() => window.__applyRev(41));

  // An inbound authoritative write must NOT be persisted back out, or an external change would
  // ping-pong between the file and the page forever.
  const state = await bootState(page);
  state.meals[0].cooked = true;
  const before = (await intents(page)).filter((i) => i.cmd === "persist").length;
  await applySnapshot(page, { rev: 42, screen: "week", state });
  const after = (await intents(page)).filter((i) => i.cmd === "persist").length;
  expect(after).toBe(before);

  // A real local tap still persists — and now re-bases onto the rev the host last gave us.
  await page.locator(".sh-card").nth(3).getByRole("button", { name: "Open" }).click();
  await page.getByRole("button", { name: "I COOKED IT" }).click();

  const persist = lastOf(await intents(page), "persist");
  expect(persist!.rev).toBe(42);
  expect(persist!.state.meals[3].cooked).toBe(true);
  expect(persist!.state.meals[0].cooked).toBe(true); // the inbound write is still there, carried

});
