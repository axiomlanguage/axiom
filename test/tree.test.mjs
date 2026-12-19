// The first piece of the editor written in Axiom (2026-12-10):
// where a file stands in the file list, said in web/src/tree.axiom
// and generated to web/src/tree.ts (docs/sketch/46-tree.axiom).
//
// The generated file is kept in the repository so the page builds without
// the core; this test holds it to what `axiom gen` gives for the text today,
// and runs it.
import assert from "node:assert/strict";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { pathToFileURL } from "node:url";

const root = new URL("../", import.meta.url).pathname;
const core = await import(`${root}out/web/core.js`);
const bytes = readFileSync(`${root}out/src/axiom_core.wasm`);
globalThis.fetch = async () => new Response(bytes, { headers: { "content-type": "application/wasm" } });
await core.loadCore("axiom_core.wasm");

const kept = readFileSync(`${root}web/src/tree.ts`, "utf8");

// Every piece of the editor written in Axiom, beside what is generated from it.
const generated = ["tree", "panels", "tabset", "live-policy", "flow-layout", "flow-view", "simulation"].map(name => "web/src/" + name);
for (const name of [...generated, "src/editor-policy", "src/implementation-policy"]) {
  test(`the generated file is what axiom gen gives for ${name}.axiom`, () => {
    const text = readFileSync(`${root}${name}.axiom`, "utf8");
    const made = core.generate(pathToFileURL(`${root}${name}.axiom`).href, text, "typescript");
    assert.equal(made.error, undefined, made.error);
    assert.deepEqual(made.notes, [], "nothing of the text is left open");
    assert.equal(made.text, readFileSync(`${root}${name}.ts`, "utf8"),
      `run: axiom gen ${name}.axiom --to typescript > ${name}.ts`);
  });
}

/** One file as the page gives it. */
function entry(path, declares, kind = "instance", within = []) {
  const parts = path.split("/");
  const name = parts.pop();
  const folder = parts.join("/");
  const above = parts.slice(0, -1).join("/");
  return { path, folder, above, folderName: parts.at(-1) ?? "", stem: name.replace(/\.(axiom|ax)$/, ""), declares, kind, within };
}

test("a file stands under the file its folder goes on with, and a set under what it stands in", { skip: !process.features.typescript && "this node does not read TypeScript" }, async () => {
  const folder = mkdtempSync(join(tmpdir(), "axiom-tree-"));
  try {
    const file = join(folder, "tree.ts");
    writeFileSync(file, kept);
    const { place } = await import(pathToFileURL(file).href);
    const entries = [
      entry("types/zone.axiom", "Zone", "set"),
      entry("types/site.axiom", "Site", "set", ["Zone"]),
      entry("types/machine.axiom", "Machine", "set", ["Site", "Zone"]),
      entry("types/host.axiom", "Host", "set", ["Machine"]),
      entry("types/device.axiom", "Device", "set", ["Machine"]),
      entry("types/cluster.axiom", "Cluster", "set", ["Host"]),
      entry("types/elsewhere.axiom", "Elsewhere", "set", ["Nowhere"]),
      entry("private.axiom", "private"),
      entry("private/home.axiom", "home"),
      entry("private/home/pc.axiom", "pc"),
      entry("private/home/pc/qa-pc.axiom", "qa_pc"),
      entry("plain/notes.axiom", "notes"),
    ];
    const parents = Object.fromEntries(place(entries).map(p => [p.path, p.parent]));
    assert.deepEqual(parents, {
      "types/zone.axiom": "",
      "types/site.axiom": "types/zone.axiom",
      "types/machine.axiom": "types/site.axiom",
      "types/host.axiom": "types/machine.axiom",
      "types/device.axiom": "types/machine.axiom",
      "types/cluster.axiom": "types/host.axiom",
      "types/elsewhere.axiom": "",
      "private.axiom": "",
      "private/home.axiom": "private.axiom",
      "private/home/pc.axiom": "private/home.axiom",
      "private/home/pc/qa-pc.axiom": "private/home/pc.axiom",
      "plain/notes.axiom": "",
    });
    assert.deepEqual(place([]), []);
  } finally {
    rmSync(folder, { recursive: true, force: true });
  }
});

// The page itself: web/shell.axiom says its parts, web/parts.axiom what each
// is written as; web/index.html is what `axiom render` writes from them.
test("the page is what axiom render writes for web/shell.axiom", () => {
  const files = ["shell", "parts"].map(name => ({
    uri: pathToFileURL(`${root}web/${name}.axiom`).href,
    text: readFileSync(`${root}web/${name}.axiom`, "utf8"),
  }));
  const made = core.renderOf(files, files[0].uri, files[1].uri, "Axiom editor", "Html");
  assert.equal(made.error, undefined, made.error);
  assert.deepEqual(made.notes, [], "every part is written out");
  assert.equal(made.text.trimEnd(), readFileSync(`${root}web/index.html`, "utf8").trimEnd(),
    "run: axiom render web/shell.axiom > web/index.html");
});

// The look of the page: web/style.axiom in the words of axiom:css;
// web/style.css is what `axiom render` writes from it.
test("the style sheet is what axiom render writes for web/style.axiom", () => {
  const uri = pathToFileURL(`${root}web/style.axiom`).href;
  const made = core.renderOf([{ uri, text: readFileSync(`${root}web/style.axiom`, "utf8") }], uri, "axiom:///css.axiom", "editor", "Css");
  assert.equal(made.error, undefined, made.error);
  assert.deepEqual(made.notes, [], "every rule is written out");
  assert.equal(made.text, readFileSync(`${root}web/style.css`, "utf8"), "run: axiom render web/style.axiom > web/style.css");
});
