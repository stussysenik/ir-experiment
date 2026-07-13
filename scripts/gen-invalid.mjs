// Generate fixtures/invalid/*.ir.json — each is a complete, otherwise-valid IR doc
// carrying exactly ONE semantic violation, named by the violation. The Nim parser
// must reject each with a pathed error message. Run once; outputs are committed.
import { writeFileSync, mkdirSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const outDir = path.join(root, "fixtures/invalid");
mkdirSync(outDir, { recursive: true });

const theme = {
  palette: { bg: "#fff", surface: "#eee", primary: "#111", accent: "#c90", text: "#000", muted: "#999" },
  typography: { titleFont: "sans-serif", bodyFont: "serif", scale: 1.0 },
  shape: { radius: "8px", borderWidth: "1px" },
  motion: { transition: "200ms ease", confetti: false },
  voice: { hello: "Ciao" }
};

// A minimal-but-complete valid document. Each case deep-clones and injects one flaw.
const base = () => ({
  irVersion: "0.1",
  meta: { name: "Test", id: "test" },
  theme: structuredClone(theme),
  state: { items: [{ id: "a", done: false, tags: ["x"] }] },
  derived: { open: { from: "items", where: { path: "done", op: "falsy" } } },
  screens: [
    {
      id: "home",
      root: {
        type: "stack", direction: "vertical", children: [
          { type: "text", value: { "$bind": "items[0].id" } },
          { type: "button", label: "Go", onTap: [{ do: "navigate", screen: "home" }] }
        ]
      }
    }
  ],
  entry: "home"
});

const cases = {
  // node carries a property outside its closed schema
  "unknown-field": (d) => { d.screens[0].root.children[0].wobble = 7; },
  // node type not in the closed v0 set
  "unknown-node-type": (d) => { d.screens[0].root.children[0] = { type: "carousel", slides: [] }; },
  // comparison op not in the closed set (in a condition)
  "unknown-op": (d) => {
    d.screens[0].root.children.push({ type: "conditional", if: { path: "items[0].done", op: "contains", value: 1 }, then: { type: "spacer" } });
  },
  // action verb not in the closed vocabulary
  "unknown-action": (d) => { d.screens[0].root.children[1].onTap = [{ do: "explode", path: "items" }]; },
  // navigate target screen does not exist
  "dangling-navigate": (d) => { d.screens[0].root.children[1].onTap = [{ do: "navigate", screen: "ghost-screen" }]; },
  // $bind root resolves to neither state nor derived
  "dangling-bind": (d) => { d.screens[0].root.children[0].value = { "$bind": "nonexistent.path" }; },
  // list source root is not a known collection
  "dangling-source": (d) => {
    d.screens[0].root.children.push({ type: "list", source: "phantoms", item: { type: "text", value: "x" } });
  },
  // set action writes into a derived (read-only) path
  "write-to-derived": (d) => { d.screens[0].root.children[1].onTap = [{ do: "set", path: "open[0].done", value: true }]; },
  // irVersion is not the supported constant
  "bad-irversion": (d) => { d.irVersion = "9.9"; },
  // entry references a screen id that does not exist
  "dangling-entry": (d) => { d.entry = "missing-screen"; },
  // derived query reads from a state path that is not an array
  "derived-from-nonarray": (d) => { d.derived.broken = { from: "items[0].id" }; },
  // input two-way bind targets a derived path (not writable)
  "input-bind-derived": (d) => { d.screens[0].root.children.push({ type: "input", bind: "open[0].done" }); },
  // intent param declares a type outside the closed set
  "bad-param-type": (d) => {
    d.intents = { markDone: { title: "Mark done", params: { at: { type: "decimal" } }, run: [{ do: "set", path: "items[$params.at].done", value: true }] } };
  },
  // intent run references a param it never declared
  "undeclared-param": (d) => {
    d.intents = { markDone: { title: "Mark done", params: { at: { type: "int" } }, run: [{ do: "set", path: "items[$params.ghostParam].done", value: true }] } };
  },
  // $params referenced outside any intent — a screen has no call to draw arguments from
  "params-outside-intent": (d) => { d.screens[0].root.children[0].value = { "$bind": "$params.at" }; },
  // intent id is not a Swift-safe identifier (the emitter never mangles; the parser rejects)
  "bad-intent-id": (d) => {
    d.intents = { Mark_Cooked: { title: "Mark done", run: [{ do: "set", path: "items[0].done", value: true }] } };
  },
  // an intent's arguments are read-only: nothing may write back into $params
  "write-to-params": (d) => {
    d.intents = { markDone: { title: "Mark done", params: { at: { type: "int" } }, run: [{ do: "set", path: "$params.at", value: 1 }] } };
  }
};

let n = 0;
for (const [name, mutate] of Object.entries(cases)) {
  const doc = base();
  mutate(doc);
  writeFileSync(path.join(outDir, `${name}.ir.json`), JSON.stringify(doc, null, 2) + "\n");
  n++;
}
console.log(`wrote ${n} invalid fixtures to fixtures/invalid/`);
