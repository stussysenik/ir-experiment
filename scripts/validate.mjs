// Validate every fixture against schema/ir.schema.json (JSON Schema draft 2020-12).
import { readFileSync, readdirSync, existsSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";
import Ajv2020 from "ajv/dist/2020.js";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const schema = JSON.parse(readFileSync(path.join(root, "schema/ir.schema.json")));
const ajv = new Ajv2020({ allErrors: true, strict: false });
const validate = ajv.compile(schema);

function check(file) {
  const doc = JSON.parse(readFileSync(file));
  const ok = validate(doc);
  return { ok, errors: validate.errors };
}

let failures = 0;
const validFiles = [
  path.join(root, "fixtures/meal-shamer.ir.json"),
  path.join(root, "fixtures/notion/workspace-dashboard.ir.json")
];

for (const ref of validFiles) {
  if (!existsSync(ref)) continue;
  const rel = path.relative(root, ref);
  const r = check(ref);
  if (!r.ok) {
    failures++;
    console.error(`FAIL ${rel}:`);
    console.error(JSON.stringify(r.errors, null, 2));
  } else {
    console.log(`OK   ${rel}`);
  }
}

process.exit(failures ? 1 : 0);
