import { defineConfig, devices } from "@playwright/test";
import { pathToFileURL, fileURLToPath } from "node:url";
import path from "node:path";

// The app is self-contained (IR embedded at build time via staticRead), so it loads
// straight from file:// — no dev server needed.
const here = path.dirname(fileURLToPath(import.meta.url));
const webRoot = pathToFileURL(path.resolve(here, "web") + "/").href;

export default defineConfig({
  testDir: "./e2e",
  fullyParallel: false,
  forbidOnly: !!process.env.CI,
  retries: 0,
  reporter: [["list"]],
  use: {
    baseURL: webRoot,
    trace: "off",
  },
  projects: [{ name: "chromium", use: { ...devices["Desktop Chrome"] } }],
});
