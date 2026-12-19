// What the editor can do (web/features.axiom): the page the button "What the
// editor can do" shows is what `axiom render` writes for it, and every part a
// person meets in the bar and in the settings has an entry there, so the page
// cannot fall behind the editor without this test saying so.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { pathToFileURL } from "node:url";

const root = new URL("../", import.meta.url).pathname;
const core = await import(`${root}out/web/core.js`);
const bytes = readFileSync(`${root}out/src/axiom_core.wasm`);
globalThis.fetch = async () => new Response(bytes, { headers: { "content-type": "application/wasm" } });
await core.loadCore("axiom_core.wasm");

const source = readFileSync(`${root}web/features.axiom`, "utf8");
const page = readFileSync(`${root}web/features.html`, "utf8");
/** The `part` of every entry: its name in web/shell.axiom or in the settings. */
const parts = new Set([...source.matchAll(/^\s*part = "([^"]+)"$/gm)].map(m => m[1]));

test("the page is what axiom render writes for web/features.axiom", () => {
  const uri = pathToFileURL(`${root}web/features.axiom`).href;
  const made = core.renderOf([{ uri, text: source }], uri, uri, "What the editor can do", "Html");
  assert.equal(made.error, undefined, made.error);
  assert.deepEqual(made.notes, [], "every entry is written out");
  assert.equal(made.text.trimEnd(), page.trimEnd(), 'run: axiom render web/features.axiom "What the editor can do" > web/features.html');
});

test("every button and place of the bar and the status bar has an entry", () => {
  const shell = readFileSync(`${root}web/shell.axiom`, "utf8");
  const bar = shell.slice(shell.indexOf("Bar top {"), shell.indexOf("Main parts {")) + shell.slice(shell.indexOf("StatusBar statusbar {"));
  const named = [...bar.matchAll(/^\s*(?:Toggle|Action|Spot|Sides) "?([\w-]+)"? \{?$/gm)].map(m => m[1]);
  assert.ok(named.length >= 10, `the bar names its parts: ${named}`);
  for (const name of named) assert.ok(parts.has(name), `web/features.axiom has no entry with part = "${name}"`);
});

test("every row of the settings has an entry", () => {
  const app = readFileSync(`${root}web/src/app.ts`, "utf8");
  const rows = [...app.matchAll(/\{ key: "\w+", name: "([^"]+)"/g)].map(m => m[1]);
  assert.ok(rows.length >= 10, `the settings name their rows: ${rows}`);
  for (const name of rows) assert.ok(parts.has(name), `web/features.axiom has no entry with part = "${name}"`);
});

test("each entry says how far it is built, and what is not built says where it is described", () => {
  const entries = [...page.matchAll(/<div class="feature (\w+)"><dt>(.*?) <span class="stand">.*?<span class="see">(.*?)<\/span>/g)];
  assert.ok(entries.length >= 40, `${entries.length} entries`);
  for (const [, stand, name, see] of entries) {
    assert.ok(["built", "partial", "open"].includes(stand), `${name}: ${stand}`);
    if (stand !== "built") assert.notEqual(see, "", `${name} is ${stand} and says where`);
  }
});
