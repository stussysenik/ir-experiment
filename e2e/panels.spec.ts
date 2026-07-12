import { test, expect, Page } from "@playwright/test";

// M6.d acceptance: the medium's devtools. The panels live in the shared JS payload, so the
// DOM driven here is the same DOM the native shell shows — only the intent bridge differs
// (window.external.invoke there, the spy-able window.__intents array here).

type Intent = { cmd: string; id?: string; prompt?: string; mode?: string };

const intents = (page: Page) =>
  page.evaluate(() => ((window as any).__intents ?? []) as Intent[]);

const event = (page: Page, ev: Record<string, unknown>) =>
  page.evaluate((e) => (window as any).__genEvent(e), ev);

async function load(page: Page) {
  page.on("dialog", (d) => d.accept());
  await page.goto("index.html");
  await page.waitForFunction(() => (window as any).__ready === true);
  await expect(page.locator("#dt")).toBeVisible();
}

test.describe("activity panel — the build log", () => {
  test("a generation run reads back as its event stream, phase by phase", async ({ page }) => {
    await load(page);
    const status = page.locator("#dt-status");
    const rows = page.locator("#dt-activity .dt-row");

    await event(page, { ev: "attemptStart", attempt: 1, provider: "cerebras", model: "gpt-oss-120b" });
    await expect(status).toHaveText("Asking Cerebras (gpt-oss-120b)… attempt 1");
    // generation is running: the UI says so, and refuses a second one
    await expect(page.locator("#dt-generate")).toBeDisabled();
    await expect(page.locator("#dt-cancel")).toBeEnabled();

    await event(page, { ev: "attemptResult", attempt: 1, valid: false, ms: 1400, error: "at $.screens[1]: expected object, got JString" });
    await expect(rows.nth(1)).toHaveClass(/dt-bad/);
    await expect(rows.nth(1)).toContainText("at $.screens[1]: expected object, got JString");
    await expect(rows.nth(1)).toContainText("1.4 s");

    await event(page, { ev: "attemptStart", attempt: 2, provider: "cerebras", model: "gpt-oss-120b" });
    await expect(status).toHaveText("Repairing (1 error)… attempt 2");

    // the wait that used to be an unexplained multi-minute freeze
    await event(page, { ev: "rateLimited", waitS: 15 });
    await expect(status).toHaveText("Rate-limited — waiting 15 s…");
    await expect(rows.nth(3)).toHaveClass(/dt-wait/);

    await event(page, { ev: "attemptResult", attempt: 2, valid: true, ms: 900, error: "" });
    await event(page, { ev: "accepted", attempts: 2, versionId: "v4" });
    await expect(status).toHaveText("Rendered v4 in 2.3 s, attempt 2"); // 1.4 s + 0.9 s
    await expect(rows).toHaveCount(6);
    await expect(page.locator("#dt-generate")).toBeEnabled();
    await expect(page.locator("#dt-cancel")).toBeDisabled();
  });

  test("a failed run names the error and releases the UI", async ({ page }) => {
    await load(page);
    await event(page, { ev: "attemptStart", attempt: 1, provider: "cerebras", model: "gpt-oss-120b" });
    await event(page, { ev: "failed", errors: ["at $.entry: no such screen", "output truncated at max_tokens"] });
    await expect(page.locator("#dt-status")).toHaveText("Could not produce valid IR: output truncated at max_tokens");
    await expect(page.locator("#dt-generate")).toBeEnabled();
  });
});

test.describe("timeline panel — version control", () => {
  const forest = {
    head: "v2",
    nodes: [
      { id: "v1", parent: null, mode: "new", prompt: "a chore wheel", depth: 0 },
      { id: "v2", parent: "v1", mode: "morph", prompt: "make it brutalist", depth: 1 },
      { id: "v3", parent: "v1", mode: "morph", prompt: "make it soft instead", depth: 1 },
    ],
  };

  test("the forest renders with head highlighted, and a node checks out", async ({ page }) => {
    await load(page);
    await page.evaluate((f) => (window as any).__timeline(f), forest);

    const nodes = page.locator("#dt-timeline .dt-node");
    await expect(nodes).toHaveCount(3);
    await expect(nodes.nth(0)).toContainText("v1 · new · a chore wheel");

    // head, and only head, is marked — for the eye and for a screen reader
    await expect(page.locator("#dt-timeline .dt-head")).toHaveCount(1);
    await expect(nodes.nth(1)).toHaveAttribute("aria-current", "true");

    // the two siblings share a branch point: same depth, deeper than their parent
    const pad = async (i: number) =>
      nodes.nth(i).evaluate((el) => parseInt((el as HTMLElement).style.paddingLeft, 10));
    expect(await pad(0)).toBeLessThan(await pad(1));
    expect(await pad(1)).toBe(await pad(2));

    // Every row must check out ITS OWN version. Clicking only the last one would pass even if
    // all three closures shared a captured loop variable — which is exactly the bug that
    // shipped to the real shell, where every row checked out the last version in the list.
    for (const id of ["v1", "v3", "v2"]) {
      await page.locator(`#dt-timeline .dt-node[data-id="${id}"]`).click();
      expect(await intents(page)).toContainEqual({ cmd: "checkout", id });
    }
    const checkouts = (await intents(page)).filter((i) => i.cmd === "checkout");
    expect(checkouts.map((i) => i.id)).toEqual(["v1", "v3", "v2"]);
  });

  test("an empty session says so rather than rendering a phantom node", async ({ page }) => {
    await load(page);
    await expect(page.locator("#dt-timeline")).toContainText("no versions yet");
    await expect(page.locator("#dt-timeline .dt-node")).toHaveCount(0);
  });
});

test.describe("inspector — view-source for a medium with no source", () => {
  const groceryItems = page => page.locator('#dt-inspect [data-path^="groceries"][data-path$=".name"]');

  test("State follows the live store; IR keeps showing the document as generated", async ({ page }) => {
    await load(page);

    // The State tab is the store, not a copy of it: 5 uncooked meals → 14 grocery ingredients.
    await expect(page.locator('#dt-inspect [data-path="meals[0].cooked"]')).toContainText("false");
    await expect(groceryItems(page)).toHaveCount(14);

    // Cook m0 through the app's own UI. The store commits; the inspector must follow.
    await page.locator(".sh-card").first().getByRole("button", { name: "Open" }).click();
    await page.getByRole("button", { name: "I COOKED IT" }).click();
    await page.getByRole("button", { name: "Back" }).click();

    await expect(page.locator('#dt-inspect [data-path="meals[0].cooked"]')).toContainText("true");
    await expect(groceryItems(page)).toHaveCount(11); // m0's 3 ingredients left the derived list

    // The IR tab shows the version's document — which the user's action did NOT rewrite.
    // Live state is a projection of the version; the version is immutable.
    await page.locator("#dt-tab-ir").click();
    await expect(page.locator('#dt-inspect [data-path="state.meals[0].cooked"]')).toContainText("false");
    await expect(page.locator("#dt-tab-ir")).toHaveClass(/dt-tab-on/);
  });
});

test.describe("prompt bar — intents out", () => {
  test("Generate sends the prompt with its edit mode; Morph is the default once mounted", async ({ page }) => {
    await load(page);
    await expect(page.locator("#dt-mode")).toHaveValue("morph"); // an app is running: the edit is a morph

    // the page announces itself, so the host can restore a session without racing the load
    expect(await intents(page)).toContainEqual({ cmd: "ready" });

    await page.locator("#dt-prompt").fill("give it a dark theme");
    await page.locator("#dt-generate").click();
    expect(await intents(page)).toContainEqual({ cmd: "generate", prompt: "give it a dark theme", mode: "morph" });
    await expect(page.locator("#dt-prompt")).toHaveValue(""); // consumed

    // an empty prompt is not an intent
    await page.locator("#dt-generate").click();
    const gens = (await intents(page)).filter((i) => i.cmd === "generate");
    expect(gens.length).toBe(1);
  });

  test("Cancel is offered only while busy, and it sends one", async ({ page }) => {
    await load(page);
    await expect(page.locator("#dt-cancel")).toBeDisabled();

    await event(page, { ev: "attemptStart", attempt: 1, provider: "cerebras", model: "gpt-oss-120b" });
    await page.locator("#dt-cancel").click();
    expect(await intents(page)).toContainEqual({ cmd: "cancel" });

    await event(page, { ev: "cancelled" });
    await expect(page.locator("#dt-status")).toHaveText("Cancelled.");
    await expect(page.locator("#dt-cancel")).toBeDisabled();
  });
});
