// The settings of a folder as the page holds a file to them
// (crates/axiom-core/src/settings.rs, the bridge operation `settingsFindings`,
// web/src/core.ts `checkAll` with the folder's settings file).
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const root = new URL("../", import.meta.url).pathname;
const { loadCore, checkAll } = await import(`${root}out/web/core.js`);

const bytes = readFileSync(`${root}out/src/axiom_core.wasm`);
globalThis.fetch = async () => new Response(bytes, { headers: { "content-type": "application/wasm" } });
await loadCore("axiom_core.wasm");

const SETTINGS = `Axiom {
    language = de
    files = "^[a-z][a-z0-9-]*\\\\.(axiom|ax)$"
    names {
        set = PascalCase
        function = camelCase
    }
}
`;
const held = { uri: "file:///axiom.axiom", text: SETTINGS };
const said = (uri, text, settings) => checkAll(uri, text, [], settings)
  .findings.filter(finding => finding.severity !== "information")
  .map(finding => `${finding.code} ${finding.severity} ${text.slice(finding.start, finding.end)}`);

test("a file is held to the settings of its folder while it is written", () => {
  const text = "// The desk takes an order and gives it to the kitchen.\norder\nSave: order -> {saved, invalid}\n";
  assert.deepEqual(said("file:///sub/OrderDesk.axiom", text, held), [
    "file-name error ",
    "language warning // The desk takes an order and gives it to the kitchen.",
    "name-case error order",
    "name-case error Save",
  ]);
  // Without the settings of a folder, and in the playground, nothing of this is asked.
  assert.deepEqual(said("file:///sub/OrderDesk.axiom", text), []);
  const kept = "// Der Tisch nimmt eine Bestellung an und gibt sie der Küche.\nOrder\nsave: Order -> {saved, invalid}\n";
  assert.deepEqual(said("file:///order-desk.axiom", kept, held), []);
});

test("the settings file itself is told what it says wrong", () => {
  const wrong = "Axiom {\n    surface = tabs\n    colour = red\n}\n";
  assert.deepEqual(said("file:///axiom.axiom", wrong, { uri: "file:///axiom.axiom", text: wrong }), [
    "settings-value error tabs",
    "settings-unknown warning colour",
  ]);
  // Its own names follow no rule of the folder.
  assert.deepEqual(said("file:///axiom.axiom", SETTINGS, held), []);
  // A file that holds no settings holds a folder to nothing.
  assert.deepEqual(said("file:///Shop.axiom", "order\n", { uri: "file:///axiom.axiom", text: "Other\n" }), []);
});

test("an exhausted filename check stays open in the editor", () => {
  const rule = { uri: held.uri, text: 'Axiom { files = regex"^(a+)+$" }\n' };
  const findings = name => checkAll("file:///" + name, "X\n", [], rule)
    .findings.filter(f => f.code.startsWith("file-name")).map(f => [f.code, f.severity]);
  assert.deepEqual(findings("a".repeat(40) + "b.ax"), [["file-name-open", "information"]]);
  assert.deepEqual(findings("b.ax"), [["file-name", "error"]]);
});

test("definitionsFirst checks resolved local references in source order only when enabled", () => {
  const uri = "file:///Flow.ax";
  const strict = { ...held, text: "Axiom { definitionsFirst = on }\n" };
  const before = "Local = Delivery & {bike}\nDelivery = {bike, train}\n";
  assert.deepEqual(said(uri, before, strict), ["definition-order error Delivery"]);
  assert.deepEqual(said(uri, before), []);
  assert.deepEqual(said(uri, before, { ...strict, text: "Axiom { definitionsFirst = off }\n" }), []);
  assert.deepEqual(said(uri, "Delivery = {bike, train}\nLocal = Delivery & {bike}\n", strict), []);
  assert.deepEqual(said(uri, "@draft\n" + before, strict), []);
});

test("definitionsFirst excludes imported declarations even when their byte position is later", () => {
  const settings = { ...held, text: "Axiom { definitionsFirst = on }\n" };
  const other = { uri: "file:///shared.ax", text: "\n".repeat(150) + "Delivery = {bike, train}\n" };
  const result = checkAll("file:///Flow.ax", 'import { Delivery } from "./shared.ax"\nLocal = Delivery & {bike}\n', [other], settings);
  assert.ok(result.marked.names.some(n => n.path === "Delivery" && n.uri === other.uri));
  assert.ok(!result.findings.some(f => f.code === "definition-order"));
});
