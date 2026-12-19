// The order of the served editor's file list by what the files declare
// (web/src/standing.ts, web/src/files.ts `rowsOf`; docs/sketch/44-stands-in.axiom, point 5).
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const root = new URL("../", import.meta.url).pathname;
const core = await import(`${root}out/web/core.js`);
const { FileOrder, entriesOf, nestingOf, noNesting } = await import(`${root}out/web/standing.js`);
const { place } = await import(`${root}out/web/tree.js`);
const fileList = await import(`${root}out/web/files.js`);
const { rowsOf } = fileList;
const { sourceUri } = await import(`${root}out/web/source-dependencies.js`);

const bytes = readFileSync(`${root}out/src/axiom_core.wasm`);
globalThis.fetch = async () => new Response(bytes, { headers: { "content-type": "application/wasm" } });
await core.loadCore("axiom_core.wasm");

// Each folder continues a zone, site or machine in the file tree.
const set = (name, within, imports = within) =>
  imports.map(other => `import { ${other} } from "./${other.toLowerCase()}.axiom"\n`).join("") +
  `\n${name} {\n${within.length ? `    in ${within.join(", ")}\n` : ""}    description: Text\n}\n`;
const model = {
  "types/lifecycle.axiom": "Lifecycle = {present, planned, retiring}\n",
  "types/zone.axiom": "Zone\n",
  "types/provider.axiom": set("Provider", ["Zone"]),
  "types/site.axiom": set("Site", ["Zone"], ["Zone", "Provider"]),
  "types/machine.axiom": set("Machine", ["Site", "Zone"]),
  "types/network.axiom": set("Network", ["Site", "Zone"]),
  "types/host.axiom": set("Host", ["Machine"]),
  "types/device.axiom": set("Device", ["Machine"]),
  "types/cluster.axiom": set("Cluster", ["Host"]),
  "private.axiom": "import { Zone } from \"./types/zone.axiom\"\n\nZone private\n",
  "private/home.axiom": "import { Site } from \"../types/site.axiom\"\n\nSite home\n",
  "private/home/pc.axiom": "import { Machine } from \"../../types/machine.axiom\"\n\nMachine pc\n",
  "private/home/pc/qa-pc.axiom": "import { Host } from \"../../../types/host.axiom\"\n\nHost qa_pc\n",
  "private/home/bench.axiom": "import { Machine } from \"../../types/machine.axiom\"\n\nMachine bench\n",
  "private/networks.axiom": "import { Network } from \"../types/network.axiom\"\n\nNetwork tailnet\n",
  // A file named like the folder beside it that does not declare its name is not one entry with it.
  "notes.axiom": "Note\n",
  "notes/one.md": "# One\n",
  "README.md": "# Model\n",
};
const files = Object.keys(model).sort();

const options = (more = {}) => ({ shows: "tree", folders: "open", names: "short", hidden: "last", noMatch: "", ...more });
const view = (more = {}) => ({ filter: "", current: "", chosen: new Map(), ...more, options: options(more.options) });

/** The rows as indented lines: `v`/`>` before an open/closed row with rows under it, `/` after a folder. */
const drawn = rows => rows.map(r => "  ".repeat(r.depth)
  + (r.key === undefined ? "  " : r.open ? "v " : "> ")
  + r.label + (r.kind === "folder" ? "/" : "") + (r.context ? " (context)" : ""));

async function nestingOfModel(texts = model) {
  let nesting = noNesting();
  const order = new FileOrder(async path => texts[path], core.standsIn, found => { nesting = found; });
  await order.update(Object.keys(texts).sort());
  return nesting;
}

test("a file whose set stands in another is shown under that set's file, a folder's owner is one entry with it", async () => {
  const nesting = await nestingOfModel();
  assert.deepEqual(drawn(rowsOf(files, nesting, view())), [
    "v notes/",
    "    one.md",
    "v types/",
    "    lifecycle.axiom",
    "  v zone.axiom",
    "      provider.axiom",
    "    v site.axiom",
    "      v machine.axiom",
    "          device.axiom",
    "        v host.axiom",
    "            cluster.axiom",
    "        network.axiom",
    "  notes.axiom",
    "v private.axiom",
    "  v home.axiom",
    "      bench.axiom",
    "    v pc.axiom",
    "        qa-pc.axiom",
    "    networks.axiom",
    "  README.md",
  ]);
});

test("a set that names several is shown once, under the first whose file is in the same folder", async () => {
  const nesting = await nestingOfModel();
  // Machine stands in Site and Zone: under site.axiom only.
  assert.equal(nesting.under.get("types/machine.axiom"), "types/site.axiom");
  const rows = rowsOf(files, nesting, view());
  for (const path of files) assert.equal(rows.filter(r => r.kind === "file" && r.path === path).length, 1, path);
  // A set whose first named set is in another folder goes on to the next one that is here.
  const texts = { ...model, "types/rack.axiom": "import { Region } from \"../places/region.axiom\"\nimport { Zone } from \"./zone.axiom\"\n\nRack {\n    in Region, Zone\n}\n", "places/region.axiom": "Region\n" };
  const moved = await nestingOfModel(texts);
  assert.equal(moved.under.get("types/rack.axiom"), "types/zone.axiom");
});

test("nothing moves on disk: every file is listed once, and the filter finds each one", async () => {
  const nesting = await nestingOfModel();
  for (const path of files) {
    const rows = rowsOf(files, nesting, view({ filter: path.toLowerCase() }));
    assert.deepEqual(rows.filter(r => r.kind === "file" && !r.context).map(r => r.path), [path], path);
  }
  // What a found file stands in is shown above it, marked as only there for it.
  assert.deepEqual(drawn(rowsOf(files, nesting, view({ filter: "cluster" }))), [
    "v types/",
    "  v zone.axiom (context)",
    "    v site.axiom (context)",
    "      v machine.axiom (context)",
    "        v host.axiom (context)",
    "            cluster.axiom",
  ]);
  assert.deepEqual(drawn(rowsOf(files, nesting, view({ filter: "qa-pc" }))), [
    "v private.axiom (context)",
    "  v home.axiom (context)",
    "    v pc.axiom (context)",
    "        qa-pc.axiom",
  ]);
});

test("a folder's owner opens like a folder; the files standing in a file start open and close by hand", async () => {
  const nesting = await nestingOfModel();
  const current = view({ options: { folders: "current" }, current: "private/home/pc/qa-pc.axiom" });
  assert.deepEqual(drawn(rowsOf(files, nesting, current)), [
    "> notes/",
    "> types/",
    "  notes.axiom",
    "v private.axiom",
    "  v home.axiom",
    "      bench.axiom",
    "    v pc.axiom",
    "        qa-pc.axiom",
    "    networks.axiom",
    "  README.md",
  ]);
  const chosen = new Map([["types", true], ["types/site.axiom>", false], ["private", false]]);
  assert.deepEqual(drawn(rowsOf(files, nesting, view({ options: { folders: "current" }, chosen }))), [
    "> notes/",
    "v types/",
    "    lifecycle.axiom",
    "  v zone.axiom",
    "      provider.axiom",
    "    > site.axiom",
    "  notes.axiom",
    "> private.axiom",
    "  README.md",
  ]);
  // Opening the owner's row opens the file; its key is the folder's.
  const owner = rowsOf(files, nesting, view()).find(r => r.path === "private.axiom");
  assert.equal(owner.kind, "file");
  assert.equal(owner.key, "private");
});

test("a ring of sets is broken: each file stands under at most one, and never under itself", () => {
  const paths = ["a.axiom", "b.axiom", "c.axiom"];
  const rule = (set, within) => ({ set: { path: [set], uri: sourceUri(`${set.toLowerCase()}.axiom`) }, in: within.map(w => ({ path: [w], uri: sourceUri(`${w.toLowerCase()}.axiom`) })), complete: true });
  const declared = {
    standing: [rule("A", ["C"]), rule("B", ["A"]), rule("C", ["B"])],
    tops: new Map(paths.map(p => [sourceUri(p), { sets: [p[0].toUpperCase()], instances: [] }])),
  };
  const nesting = nestingOf(paths, declared);
  assert.equal(nesting.under.size, 2);
  const rows = rowsOf(paths, nesting, view());
  assert.deepEqual(rows.map(r => r.path).sort(), paths);
  assert.equal(rows.filter(r => r.depth === 0).length, 1);
});

test("the list reads each Axiom file once, again only when it changed, and says when the order changed", async () => {
  const texts = { ...model };
  const reads = [];
  const orders = [];
  const order = new FileOrder(async path => { reads.push(path); return texts[path]; }, core.standsIn, found => orders.push(found));
  await order.update(files);
  assert.deepEqual(reads.sort(), files.filter(p => p.endsWith(".axiom")).sort());
  assert.equal(orders.length, 1);
  reads.length = 0;
  await order.update(files, ["types/device.axiom"]);
  assert.deepEqual(reads, ["types/device.axiom"]);
  assert.equal(orders.length, 1, "the same order is not told again");
  // Device now stands in a Site: it moves under site.axiom.
  texts["types/device.axiom"] = set("Device", ["Site"]);
  await order.update(files, ["types/device.axiom"]);
  assert.equal(orders.length, 2);
  assert.equal(orders[1].under.get("types/device.axiom"), "types/site.axiom");
  // A file that could not be read is asked for again the next time.
  reads.length = 0;
  const failing = new FileOrder(async path => { reads.push(path); if (path === "types/host.axiom" && reads.filter(r => r === path).length === 1) throw new Error("no answer"); return texts[path]; }, core.standsIn, () => {});
  await failing.update(files);
  await failing.update(files);
  assert.equal(reads.filter(r => r === "types/host.axiom").length, 2);
});

test("the entries the placement reads say where each file is, what it declares and what a set stands in", () => {
  const sources = Object.entries(model).filter(([path]) => path.endsWith(".axiom")).map(([path, text]) => ({ uri: sourceUri(path), text }));
  const entries = new Map(entriesOf(files, core.standsIn(sources)).map(entry => [entry.path, entry]));
  assert.deepEqual(entries.get("private/home/pc.axiom"), {
    path: "private/home/pc.axiom", folder: "private/home", above: "private", folderName: "home", stem: "pc",
    declares: "pc", kind: "instance", within: [],
  });
  assert.deepEqual(entries.get("types/machine.axiom"), {
    path: "types/machine.axiom", folder: "types", above: "", folderName: "types", stem: "machine",
    declares: "Machine", kind: "set", within: ["Site", "Zone"],
  });
  assert.deepEqual(entries.get("README.md"), {
    path: "README.md", folder: "", above: "", folderName: "", stem: "README",
    declares: "", kind: "other", within: [],
  });
  assert.equal(entries.get("types/zone.axiom").kind, "set");
  assert.equal(entries.get("types/lifecycle.axiom").kind, "other");
});

// The rules of the placement (web/src/tree.axiom, generated to tree.ts), on plain entries.
const entry = (path, declares = "", kind = "other", within = []) => {
  const folder = path.includes("/") ? path.slice(0, path.lastIndexOf("/")) : "";
  const name = path.slice(path.lastIndexOf("/") + 1);
  return {
    path, folder, above: folder.includes("/") ? folder.slice(0, folder.lastIndexOf("/")) : "",
    folderName: folder.slice(folder.lastIndexOf("/") + 1), stem: name.slice(0, name.lastIndexOf(".")), declares, kind, within,
  };
};
const parents = entries => Object.fromEntries(place(entries).map(({ path, parent }) => [path, parent]));

test("place: a file of a folder that goes on with an instance stands under the file declaring it", () => {
  assert.deepEqual(parents([
    entry("private.axiom", "private", "instance"),
    entry("private/home.axiom", "home", "instance"),
    entry("private/home/pc.axiom", "pc", "instance"),
    entry("private/home/notes.md"),
    entry("work.axiom", "Work", "set"),
    entry("work/one.axiom", "one", "instance"),
  ]), {
    "private.axiom": "",
    "private/home.axiom": "private.axiom",
    "private/home/pc.axiom": "private/home.axiom",
    "private/home/notes.md": "private/home.axiom",
    "work.axiom": "",
    "work/one.axiom": "",
  });
});

test("place: a set file stands under the first set it names that a set file of its folder declares", () => {
  assert.deepEqual(parents([
    entry("types/zone.axiom", "Zone", "set"),
    entry("types/site.axiom", "Site", "set", ["Zone"]),
    entry("types/machine.axiom", "Machine", "set", ["Region", "Site", "Zone"]),
    entry("types/rack.axiom", "Rack", "instance", ["Site"]),
    entry("other/host.axiom", "Host", "set", ["Machine"]),
    entry("types/self.axiom", "Self", "set", ["Self"]),
  ]), {
    "types/zone.axiom": "",
    "types/site.axiom": "types/zone.axiom",
    "types/machine.axiom": "types/site.axiom",
    "types/rack.axiom": "",
    "other/host.axiom": "",
    "types/self.axiom": "",
  });
});

test("the system of the folder stands apart under System, closed until it is needed", () => {
  const { groupedRows, isSystem, SYSTEM } = fileList;
  const paths = ["README.axiom", "examples/a.axiom", "lib/css.axiom", "web/src/app.ts", "axiom:/ui.axiom", "library.axiom"];
  const system = ["lib", "web"];
  assert.ok(isSystem("lib/css.axiom", system) && isSystem("axiom:/ui.axiom", system) && !isSystem("library.axiom", system));
  const options = { shows: "tree", folders: "current", names: "short", hidden: "last", noMatch: "" };
  const view = (over = {}) => ({ filter: "", current: "README.axiom", chosen: new Map(), options, ...over });
  const labels = rows => rows.map(row => `${"  ".repeat(row.depth)}${row.label}`);
  assert.deepEqual(labels(groupedRows(paths, system, noNesting(), view())), ["examples", "library.axiom", "README.axiom", "System"]);
  // Opened by hand or by the filter.
  assert.deepEqual(labels(groupedRows(paths, system, noNesting(), view({ chosen: new Map([[SYSTEM, true]]) }))), ["examples", "library.axiom", "README.axiom", "System", "  axiom:", "  lib", "  web/src"]);
  // An open file of it leaves it closed: its tab says it is open.
  assert.deepEqual(labels(groupedRows(paths, system, noNesting(), view({ current: "lib/css.axiom" }))), ["examples", "library.axiom", "README.axiom", "System"]);
  assert.deepEqual(labels(groupedRows(paths, system, noNesting(), view({ filter: "css" }))), ["System", "  lib", "    css.axiom"]);
  // Nothing of it found: no row System.
  assert.deepEqual(labels(groupedRows(paths, system, noNesting(), view({ filter: "readme" }))), ["README.axiom"]);
});

const { FileQuery, FileSearch } = await import(`${root}out/web/file-search.js`);

test("file search prefers a literal anywhere, keeps original offsets, and bounds fuzzy matches", () => {
  const selected = (text, query) => {
    const hit = new FileQuery(query).match(text);
    return hit && text.slice(hit.start, hit.end);
  };
  assert.equal(selected("🧭 Sternwrate\nDIE STERNWARTE", "Sternwarte"), "STERNWARTE");
  assert.equal(selected("🧭 Überflug", "übrflg"), "Überflug");
  assert.equal(selected("docs/MyFileName.ax", "mflnm"), "MyFileNam");
  for (const typo of ["sternwrate", "sternworte", "sternwarteb", "sternwate"]) {
    assert.equal(selected("Eine Sternwarte hier", typo), "Sternwarte", typo);
  }
  assert.equal(selected("a.x + [", ".x + ["), ".x + [");
  assert.equal(selected("no\nthing", "nothing"), undefined);
  assert.equal(selected("a very long distance to b and c", "abc"), undefined);
  assert.equal(selected("ab", "ac"), undefined);
  assert.equal(selected("abc", ""), undefined);
});

test("file search shows each file once with its best match, preserving parents and System", async () => {
  const texts = {
    "a.ax": "compass",
    "b.ax": "intro\n🧭 ComPasss!",
    "compass.ax": "compass",
    "folder/c.ax": "🧭 Compass!",
    "parent.ax": "elsewhere",
    "child.ax": "Compass!",
    "lib/map.ts": "const direction = 'Compass';",
    "axiom:/test.axiom": "a compass",
  };
  const paths = Object.keys(texts);
  const search = new FileSearch(async path => texts[path], path => path === "b.ax" ? texts[path] : undefined);
  await search.search(paths, new FileQuery("compass"), () => {});
  assert.equal(search.hits.get("compass.ax").rank, 0);
  assert.equal(search.hits.get("compass.ax").preview.match, "compass");
  assert.equal(search.hits.get("a.ax").rank, 1);
  assert.deepEqual(search.hits.get("b.ax").preview, { line: 2, before: "🧭 ", match: "ComPass", after: "s!" });
  const nesting = noNesting();
  nesting.under.set("child.ax", "parent.ax");
  for (const shows of ["tree", "list"]) {
    const rows = fileList.groupedRows(paths, ["lib"], nesting, view({ filter: "compass", hits: search.hits, options: { shows } }));
    const found = rows.filter(row => row.kind === "file" && !row.context).map(row => row.path);
    assert.equal(found[0], "compass.ax");
    assert.deepEqual(found.sort(), paths.filter(path => path !== "parent.ax").sort());
    assert.ok(rows.some(row => row.key === fileList.SYSTEM && row.open));
    if (shows === "tree") assert.ok(rows.some(row => row.path === "parent.ax" && row.context));
  }
});

test("search reads uncached files in bounded batches, tolerates missing files and refreshes changed ones", async () => {
  const paths = Array.from({ length: 520 }, (_, n) => `${n}.ax`);
  const texts = new Map([["519.ax", "NavigationPoint"]]);
  let live = 0, peak = 0, reads = 0;
  const search = new FileSearch(async path => {
    assert.notEqual(path, "0.ax");
    ++reads;
    peak = Math.max(peak, ++live);
    await Promise.resolve();
    --live;
    if (path === "10.ax") throw new Error("gone");
    return texts.get(path) ?? "";
  }, path => path === "0.ax" ? "unrelated" : undefined);
  const query = new FileQuery("NavigatoinPoint");
  await search.search(paths, query, () => {});
  assert.deepEqual([...search.hits.keys()], ["519.ax"]);
  assert.equal(search.hits.get("519.ax").preview.match, "NavigationPoint");
  assert.ok(peak <= 8);
  texts.set("519.ax", "other");
  search.invalidate(["519.ax"]);
  await search.search(paths, query, () => {});
  assert.equal(reads, 519 + 2, "only the changed and failed files need to be read again");
  assert.equal(search.hits.size, 0);
});

test("a slow result from an earlier query cannot overwrite the new search or reappear after Escape", async () => {
  let release, reading;
  const started = new Promise(resolve => { reading = resolve; });
  const search = new FileSearch(async (path, signal) => {
    if (path === "next.ax") return "ready";
    reading(signal);
    return new Promise(resolve => { release = resolve; });
  }, () => undefined);
  const old = search.search(["first.ax"], new FileQuery("obsolete"), () => assert.fail("stale result"));
  const signal = await started;
  const next = search.search(["next.ax"], new FileQuery("next"), () => {});
  assert.equal(signal.aborted, true);
  release("obsolete");
  await Promise.all([old, next]);
  assert.deepEqual([...search.hits.keys()], ["next.ax"]);
  await search.search(["next.ax"], new FileQuery(""), () => {});
  assert.equal(search.hits.size, 0);
});

test("clearing the search discards cached text for files outside the change feed", async () => {
  let disk = "a balloon";
  const search = new FileSearch(async () => disk, () => undefined);
  const run = text => search.search(["note.md"], new FileQuery(text), () => {});
  await run("balloon");
  assert.equal(search.hits.size, 1);
  await run("");
  disk = "a kite";
  await run("balloon");
  assert.equal(search.hits.size, 0);
});

test("Enter is consumed before the editor can focus and replace the selected hit with a newline", () => {
  const filter = new EventTarget();
  const root = { querySelectorAll: () => [{ dataset: { path: "open.ax" } }] };
  const search = new FileSearch(async () => undefined, () => undefined);
  const enter = Object.assign(new Event("keydown", { cancelable: true }), { key: "Enter" });
  let opened;
  const list = new fileList.FileList(root, path => {
    opened = { path, prevented: enter.defaultPrevented };
  }, search);
  list.wire(filter, () => {});
  filter.dispatchEvent(Object.assign(new Event("keydown"), { key: "Enter", isComposing: true }));
  assert.equal(opened, undefined);
  filter.dispatchEvent(enter);
  assert.deepEqual(opened, { path: "open.ax", prevented: true });
});
