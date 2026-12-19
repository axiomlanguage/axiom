// The imports of the file open in the served editor (web/src/source-dependencies.ts):
// which files it reads, and that the first check of an opened file already sees them.
import assert from "node:assert/strict";
import { copyFileSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { pathToFileURL } from "node:url";
import { test } from "node:test";

const root = new URL("../", import.meta.url).pathname;
const core = await import(`${root}out/web/core.js`);
const { OpenImports, dependencies, sourceUri } = await import(`${root}out/web/source-dependencies.js`);

const bytes = readFileSync(`${root}out/src/axiom_core.wasm`);
globalThis.fetch = async () => new Response(bytes, { headers: { "content-type": "application/wasm" } });
await core.loadCore("axiom_core.wasm");

/** A folder as the file API serves it, counting what is read. */
function folder(files) {
  const reads = [];
  const read = async path => { reads.push(path); return files[path]; };
  return { reads, read };
}

/** What the editor reports about imports and names for an open file, given what it holds beside it. */
const missing = (path, text, beside) => core.checkAll(sourceUri(path), text, beside).findings
  .filter(f => f.code === "missing-import" || f.code === "missing-reference")
  .map(f => `${f.code}: ${text.slice(f.start, f.end)}`);

// A chain three files deep below the open one, with one file that three files import,
// in nested folders, imported with `./` and `../`.
const model = {
  "core/lifecycle.axiom": "Lifecycle = {present, planned, retiring}\n",
  "core/zones.axiom": "import { Lifecycle } from \"./lifecycle.axiom\"\n\nZone\n\nZone private\nZone work\n",
  "places/sites.axiom": "import { Zone, private } from \"../core/zones.axiom\"\nimport { Lifecycle } from \"../core/lifecycle.axiom\"\n\nSite\n\nSite home {\n    zone = private\n}\n",
  "hardware/machine.axiom": "import { Site } from \"../places/sites.axiom\"\nimport { Lifecycle } from \"../core/lifecycle.axiom\"\n\nMachine\n",
  "hardware/servers.axiom": "import { Zone, private } from \"../core/zones.axiom\"\nimport { home } from \"../places/sites.axiom\"\nimport { Machine } from \"./machine.axiom\"\n\nMachine pc {\n    zone = private\n    site = home\n}\n",
};
const entry = "hardware/servers.axiom";

test("an open file reads its imports through ../ and ./, each file once, all levels deep", async () => {
  const { reads, read } = folder(model);
  const loaded = await dependencies(entry, model[entry], core.sourceImports, read);
  assert.deepEqual(reads.sort(), ["core/lifecycle.axiom", "core/zones.axiom", "hardware/machine.axiom", "places/sites.axiom"]);
  assert.deepEqual([...loaded.paths].sort(), reads);
  assert.deepEqual(missing(entry, model[entry], loaded.sources), []);
});

test("more than 32 files below the open one are all read", async () => {
  // a0 imports a1, which imports a2, …: forty files in one chain, each declaring a set of its own.
  const files = {};
  for (let i = 1; i <= 40; i++) {
    files[`chain/a${i}.axiom`] = (i < 40 ? `import { L${i + 1} } from "./a${i + 1}.axiom"\n\n` : "") + `L${i}\n`;
  }
  const open = "chain/a0.axiom", text = "import { L1 } from \"./a1.axiom\"\n\nL1 one\n";
  const { reads, read } = folder(files);
  const loaded = await dependencies(open, text, core.sourceImports, read);
  assert.equal(reads.length, 40);
  assert.equal(loaded.sources.length, 40);
  assert.deepEqual(missing(open, text, loaded.sources), []);
});

test("an opened file is checked the first time with its imports already held", async () => {
  const { read } = folder(model);
  let changed = 0;
  const imports = new OpenImports(core.sourceImports, read, () => true, () => { changed++; });
  // What the page did before: the first check ran with nothing held, and every imported name was missing.
  assert.ok(missing(entry, model[entry], imports.sources(entry)).some(m => m.startsWith("missing-import")));
  await imports.open(entry, model[entry]);
  assert.deepEqual(missing(entry, model[entry], imports.sources(entry)), []);
  assert.ok(imports.covers(entry, "core/lifecycle.axiom"));
  // The check that follows asks for the same imports: nothing is read again, nothing is drawn again.
  imports.follow(entry, model[entry]);
  await new Promise(resolve => setTimeout(resolve, 200));
  assert.equal(changed, 0);
  // Another file holds nothing of this one's.
  assert.deepEqual(imports.sources("places/sites.axiom"), []);
});

test("a read of the imports that failed is tried again at the next check", async () => {
  let fail = true;
  const read = async path => { if (fail) throw new Error("the server did not answer"); return model[path]; };
  let changed = 0;
  const imports = new OpenImports(core.sourceImports, read, () => true, () => { changed++; }, 0);
  // The first read fails for every file: nothing is held, and nothing claims to be.
  await imports.open(entry, model[entry]);
  assert.equal(imports.sources(entry).length, 0);
  fail = false;
  imports.follow(entry, model[entry]);
  await new Promise(resolve => setTimeout(resolve, 50));
  assert.equal(imports.sources(entry).length, 4);
  assert.equal(changed, 1);
});

test("a file written into the folder later is read when the open file's imports are asked for again", async () => {
  const files = { ...model };
  delete files["hardware/machine.axiom"];
  const { read } = folder(files);
  let changed = 0;
  const imports = new OpenImports(core.sourceImports, read, () => true, () => { changed++; }, 0);
  await imports.open(entry, model[entry]);
  assert.ok(missing(entry, model[entry], imports.sources(entry)).some(m => m.startsWith("missing-import")));
  // The page asks again when a file it tried to read appears (poll in app.ts).
  assert.ok(imports.covers(entry, "hardware/machine.axiom"));
  files["hardware/machine.axiom"] = model["hardware/machine.axiom"];
  imports.follow(entry, model[entry], true);
  await new Promise(resolve => setTimeout(resolve, 50));
  assert.equal(changed, 1);
  assert.deepEqual(missing(entry, model[entry], imports.sources(entry)), []);
});

test("a read that another file overtook is dropped", async () => {
  let release;
  const slow = new Promise(resolve => { release = resolve; });
  const read = async path => { await slow; return model[path]; };
  let open = entry;
  const imports = new OpenImports(core.sourceImports, read, path => path === open, () => {}, 0);
  const first = imports.open(entry, model[entry]);
  open = "places/sites.axiom";
  const second = imports.open(open, model[open]);
  release();
  await Promise.all([first, second]);
  assert.deepEqual(imports.sources(entry), []);
  assert.deepEqual(imports.sources(open).map(s => s.uri).sort(), [sourceUri("core/lifecycle.axiom"), sourceUri("core/zones.axiom")]);
});

// A folder beside a file goes on with what the file declares (crates/axiom-core/src/analysis.rs
// `continuations`): `on_the_go/book/qa-book.axiom` is `on_the_go.book.qa_book`.
const continued = {
  "types/site.axiom": "Site\n",
  "types/machine.axiom": "Machine\n",
  "types/host.axiom": "Host\n",
  "private/on_the_go.axiom": "import { Site } from \"../types/site.axiom\"\n\nSite on_the_go {\n    country = \"CH\"\n}\n",
  "private/on_the_go/book.axiom": "import { Machine } from \"../../types/machine.axiom\"\n\nMachine book {\n    form = laptop\n}\n",
  "private/on_the_go/book/qa-book.axiom": "import { Host } from \"../../../types/host.axiom\"\n\nHost qa_book {\n    hostname = \"qa-book\"\n}\n",
  "private/home/pc/qa-pc.axiom": "import { Host } from \"../../../types/host.axiom\"\nimport { on_the_go } from \"../../on_the_go.axiom\"\n\nHost qa_pc {\n    agent = on_the_go.book.qa_book\n}\n",
  "private/other.axiom": "Other\n",
};
const pc = "private/home/pc/qa-pc.axiom";

test("the folder beside a file read is read with it, so a name through the folders resolves", async () => {
  const listed = Object.keys(continued);
  // Only the imports: the name through the folder is missing, as the page showed it.
  const bare = await dependencies(pc, continued[pc], core.sourceImports, folder(continued).read);
  assert.ok(missing(pc, continued[pc], bare.sources).some(m => m.includes("on_the_go.book.qa_book")));
  const { reads, read } = folder(continued);
  const loaded = await dependencies(pc, continued[pc], core.sourceImports, read, listed);
  assert.deepEqual(missing(pc, continued[pc], loaded.sources), []);
  assert.deepEqual(reads.sort(), ["private/on_the_go.axiom", "private/on_the_go/book.axiom", "private/on_the_go/book/qa-book.axiom", "types/host.axiom", "types/machine.axiom", "types/site.axiom"]);
  assert.ok(loaded.folders.has("private/on_the_go/"));
});

test("a file written into such a folder later has the open file's imports read again", async () => {
  const files = { ...continued };
  const listed = Object.keys(files).filter(f => f !== "private/on_the_go/book/qa-book.axiom");
  let changed = 0;
  const imports = new OpenImports(core.sourceImports, folder(files).read, () => true, () => { changed++; }, 0, () => listed);
  await imports.open(pc, continued[pc]);
  assert.ok(missing(pc, continued[pc], imports.sources(pc)).length > 0);
  // The page reads its folder again when a file appears that stands in a folder it read (poll in app.ts).
  assert.ok(imports.covers(pc, "private/on_the_go/book/qa-book.axiom"));
  assert.ok(!imports.covers(pc, "private/other.axiom"));
  listed.push("private/on_the_go/book/qa-book.axiom");
  imports.follow(pc, continued[pc], true);
  await new Promise(resolve => setTimeout(resolve, 50));
  assert.equal(changed, 1);
  assert.deepEqual(missing(pc, continued[pc], imports.sources(pc)), []);
});

test("a file's Markdown imports are read too, so README.axiom has nothing missing", async () => {
  // README.axiom imports four Markdown files of docs/ (`import Language from "./docs/language.md"`).
  const text = readFileSync(`${root}README.axiom`, "utf8");
  const reads = [];
  const read = async path => {
    reads.push(path);
    try { return readFileSync(`${root}${path}`, "utf8"); } catch { return undefined; }
  };
  const loaded = await dependencies("README.axiom", text, core.sourceImports, read);
  for (const md of ["docs/language.md", "docs/graph.md", "docs/project-configuration.md", "docs/surfaces.md"]) assert.ok(reads.includes(md), md);
  const gone = missing("README.axiom", text, loaded.sources);
  assert.deepEqual(gone.filter(m => /language|graph|configuration|surfaces/i.test(m)), []);
  // A file that is not one the language imports is not asked for.
  const other = await dependencies("a.axiom", "import x from \"./notes.txt\"\n", core.sourceImports, read);
  assert.equal(other.paths.size, 0);
});


test("a tab switch reuses plain documents and invalidates edits, settings, removals and old handles", async () => {
  const dir = mkdtempSync(join(tmpdir(), "axiom-analysis-"));
  try {
    for (const file of ["core", "highlight", "readers", "notation-map"])
      copyFileSync(join(root, "out/web/" + file + ".js"), join(dir, (file === "readers" ? "original" : file) + ".js"));
    writeFileSync(join(dir, "package.json"), '{"type":"module"}');
    writeFileSync(join(dir, "readers.js"), [
      'import * as original from "./original.js";',
      'export {read, diagnose, fileLinks} from "./original.js";',
      'export const reads = [];',
      'export function parseDocument(...args) { reads.push(args[0].uri); return original.parseDocument(...args); }',
    ].join("\n"));
    const api = await import(pathToFileURL(join(dir, "core.js")));
    const { reads } = await import(pathToFileURL(join(dir, "readers.js")));
    await api.loadCore("axiom_core.wasm");
    const main = { uri: sourceUri("main.ax"), text: 'import { T } from "./type.ax"\nuses T' };
    const type = { uri: sourceUri("type.ax"), text: "T" };
    const check = (file, beside, settings) => api.checkAll(file.uri, file.text, beside, settings).findings;
    assert.deepEqual(check(main, [type]), []);
    assert.deepEqual(check(type, [main]), []);
    assert.deepEqual(reads.splice(0), [main.uri, type.uri]);
    type.text = "Other";
    assert.ok(check(main, [type]).some(f => f.code === "missing-import-name"));
    assert.deepEqual(reads.splice(0), [type.uri]);
    check(main, []);
    check(main, [type]);
    assert.deepEqual(reads.splice(0), [type.uri]);
    const settings = { uri: sourceUri("axiom.axiom"), text: "Axiom { notation = en }" };
    check(main, [type], settings);
    settings.text = "Axiom {}";
    check(main, [type], settings);
    assert.deepEqual(reads.splice(0), [main.uri, type.uri, main.uri, type.uri]);
    await api.loadCore("axiom_core.wasm");
    check(main, [type], settings);
    assert.deepEqual(reads, [main.uri, type.uri]);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
