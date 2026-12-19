// The architecture diagram of the page (web/src/hierarchy.ts,
// docs/sketch/45-hierarchy.axiom): the core in WebAssembly reads the boxes
// from a file and the folder beside it, the page finds the box at the caret
// and draws the arrows between the boxes it shows.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const root = new URL("../", import.meta.url).pathname;
const { loadCore, hierarchyOf } = await import(`${root}out/web/core.js`);
const { boxesOf, linkFields, partAt, drawnLinks, curve, opsIn, opAt, chains } = await import(`${root}out/web/hierarchy.js`);

const bytes = readFileSync(`${root}out/src/axiom_core.wasm`);
globalThis.fetch = async () => new Response(bytes, { headers: { "content-type": "application/wasm" } });
await loadCore("axiom_core.wasm");

const uri = path => `file:///${path}`;
const types = "Zone\nNetwork\nSite\nMachine\nDistribution = {k3s, kubernetes}\nHost {\n    networks: List(Network)\n    description: Text\n}\nCluster {\n    distribution: Distribution\n    agents: List(Host)\n}\n";
const host = `import { Host, Cluster } from "../../../types.axiom"
import { tailnet } from "../../networks.axiom"

Host qa_pc {
    networks = [tailnet]
    description = "Always on."

    Cluster k3s {
        distribution = k3s
    }
}
`;
const beside = [
  { uri: uri("types.axiom"), text: types },
  { uri: uri("private/networks.axiom"), text: 'import { Network } from "../types.axiom"\n\nNetwork tailnet\n' },
  { uri: uri("private/home.axiom"), text: 'import { Site } from "../types.axiom"\n\nSite home\n' },
  { uri: uri("private/home/pc.axiom"), text: 'import { Machine } from "../../types.axiom"\n\nMachine pc\n' },
  { uri: uri("private/home/pc/qa-pc.axiom"), text: host },
];
const zone = 'import { Zone } from "./types.axiom"\n\nZone private\n';

test("a zone is drawn with everything its folder holds, and a field that names an instance is an arrow", () => {
  const h = hierarchyOf(uri("private.axiom"), zone, beside);
  const boxes = boxesOf(h.parts);
  assert.deepEqual([...boxes.keys()], ["private", "private.home", "private.home.pc", "private.home.pc.qa_pc", "private.home.pc.qa_pc.k3s", "private.tailnet"]);
  assert.equal(boxes.get("private.home.pc.qa_pc").type, "Host");
  assert.equal(boxes.get("private.home.pc.qa_pc").description, "Always on.");
  // `distribution = k3s` names a member of Distribution, not the cluster called k3s.
  assert.deepEqual(h.links.map(l => [l.from, l.field, l.to, l.outside]), [["private.home.pc.qa_pc", "networks", "private.tailnet", false]]);
  assert.deepEqual(linkFields(h.links), ["networks"]);
  assert.equal(drawnLinks(h.links, new Set()).length, 1);
  assert.equal(drawnLinks(h.links, new Set(["networks"])).length, 0);
});

test("the box at the caret is the innermost one whose block holds it", () => {
  // What it stands inside is named as far as the files above it are read.
  assert.deepEqual(hierarchyOf(uri("private/home/pc/qa-pc.axiom"), host, beside).around, ["home", "pc"]);
  const h = hierarchyOf(uri("private/home/pc/qa-pc.axiom"), host, [...beside, { uri: uri("private.axiom"), text: zone }]);
  assert.deepEqual(h.around, ["private", "home", "pc"]);
  const at = text => ({ uri: uri("private/home/pc/qa-pc.axiom"), at: host.indexOf(text) });
  assert.equal(partAt(h.parts, at("distribution = k3s"))?.id, "private.home.pc.qa_pc.k3s");
  assert.equal(partAt(h.parts, at("networks = [tailnet]"))?.id, "private.home.pc.qa_pc");
  assert.equal(partAt(h.parts, { uri: uri("elsewhere.axiom"), at: 10 }), null);
  // The network is not in this file's boxes: its arrow is text in the box.
  assert.deepEqual(h.links.map(l => [l.to, l.outside]), [["private.tailnet", true]]);
  assert.equal(drawnLinks(h.links, new Set()).length, 0);
});

test("an arrow leaves the side that faces the box it goes to", () => {
  const a = { left: 0, top: 0, right: 100, bottom: 50 };
  const right = curve(a, { left: 200, top: 0, right: 300, bottom: 50 });
  assert.match(right.d, /^M100,25 C.* 200,25$/);
  const below = curve(a, { left: 0, top: 100, right: 100, bottom: 150 });
  assert.match(below.d, /^M50,50 C.* 50,100$/);
  // A box inside the other is reached at its top.
  const inside = curve({ left: 0, top: 0, right: 300, bottom: 300 }, { left: 10, top: 40, right: 110, bottom: 90 });
  assert.match(inside.d, /^M150,0 C.* 60,40$/);
});

test("a file without instances draws no box, but every statement is an operation", () => {
  const h = hierarchyOf(uri("types.axiom"), types, []);
  assert.deepEqual({ ...h, operations: [] }, { around: [], parts: [], links: [], cut: false, operations: [] });
  assert.deepEqual(h.operations.filter(op => op.inside === null).map(op => `${op.kind} ${op.name}`),
    ["set Zone", "set Network", "set Site", "set Machine", "value Distribution", "set Host", "set Cluster"]);
  assert.deepEqual(opsIn(h.operations, "set:Host").map(op => `${op.kind} ${op.name} ${op.detail}`),
    ["field networks : List(Network)", "field description : Text"]);
});

test("the flow of a file runs through the boxes in the order of the text", () => {
  const h = hierarchyOf(uri("private/home/pc/qa-pc.axiom"), host, beside);
  const ops = h.operations;
  assert.deepEqual(ops.map(op => [op.kind, op.id, op.inside]), [
    ["import", "import:0", null],
    ["import", "import:1", null],
    ["instance", "home.pc.qa_pc", null],
    ["value", "value:qa_pc.networks", "home.pc.qa_pc"],
    ["value", "value:qa_pc.description", "home.pc.qa_pc"],
    ["instance", "home.pc.qa_pc.k3s", "home.pc.qa_pc"],
    ["value", "value:qa_pc.k3s.distribution", "home.pc.qa_pc.k3s"],
  ]);
  // One chain per block: the file, the host, the cluster.
  assert.deepEqual(chains(ops), [
    ["import:0", "import:1"],
    ["import:1", "home.pc.qa_pc"],
    ["value:qa_pc.networks", "value:qa_pc.description"],
    ["value:qa_pc.description", "home.pc.qa_pc.k3s"],
  ]);
  // The caret in a value is the value, not the box around it.
  assert.equal(opAt(ops, host.indexOf("tailnet]"))?.id, "value:qa_pc.networks");
  assert.equal(opAt(ops, host.indexOf("Cluster k3s"))?.id, "home.pc.qa_pc.k3s");
  // `networks = [tailnet]` reads the network: outside the boxes of this file,
  // by its name as far as the files above it are read.
  assert.deepEqual(ops[3].reads, ["tailnet"]);
});

test("a box its type's `in` does not allow there carries the finding of check", () => {
  const sets = 'Site\nHost\nMachine {\n    in Site\n}\n';
  const text = 'import { Site, Host, Machine } from "./sets.axiom"\n\nSite home {\n    Machine pc\n}\nHost h {\n    Machine wrong\n}\n';
  const boxes = boxesOf(hierarchyOf(uri("a.axiom"), text, [{ uri: uri("sets.axiom"), text: sets }]).parts);
  assert.equal(boxes.get("home.pc").misplaced, null);
  assert.equal(boxes.get("h.wrong").misplaced, "A Machine stands in Site; wrong stands in a Host.");
});

test("a box is drawn by the show line of its type, with the icon its type or the instance names", () => {
  const types = "Host {\n    hostname: Text\n    icon: Icon = server\n}\nIcon server {\n    shape = body\n    Rect2 body { x = 4, y = 4, width = 16, height = 16 }\n}\nIcon laptop {\n    shape = lid\n    Rect2 lid { x = 2, y = 6, width = 20, height = 10 }\n}\nDestination\nDestination Boxes {\n    Host = '<b>$icon $name</b> <small>$hostname</small>$children'\n}\nshow Host = Boxes\n";
  const hosts = 'import { Host, laptop } from "./types.axiom"\n\nHost qa_pc {\n    hostname = "qa-pc"\n    Host inner\n}\nHost qa_laptop {\n    hostname = "qa-laptop"\n    icon = laptop\n}\n';
  const h = hierarchyOf(uri("hosts.axiom"), hosts, [{ uri: uri("types.axiom"), text: types }]);
  const boxes = boxesOf(h.parts);
  const pc = boxes.get("qa_pc");
  assert.match(pc.icon, /^<svg[\s\S]*width="16"/);
  assert.match(boxes.get("qa_laptop").icon, /width="20"/);
  // The face is the show line's text with the icon in it; what stands inside
  // is a box of the diagram, not part of the face.
  assert.match(pc.face.shown, /^<b><svg[\s\S]*qa_pc<\/b> <small>qa-pc<\/small>$/);
  assert.equal(boxes.get("qa_pc.inner").type, "Host");
  // An icon is never an arrow.
  assert.deepEqual(h.links, []);
});

test("a box whose type has no show line keeps the face of the page", () => {
  const h = hierarchyOf(uri("private.axiom"), zone, beside);
  assert.equal(boxesOf(h.parts).get("private").face, null);
  assert.equal(boxesOf(h.parts).get("private").icon, null);
});

test("a draft is drawn as it is written", () => {
  const h = hierarchyOf(uri("d.axiom"), "@draft\nHost\nHost qa_pc\n", []);
  assert.deepEqual(h.operations.map(op => `${op.kind} ${op.name}`), ["set Host", "instance qa_pc"]);
  assert.deepEqual([...boxesOf(h.parts).keys()], ["qa_pc"]);
});
