// The architecture diagram of the page (web/src/hierarchy.ts):
// the core in WebAssembly reads the boxes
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
import { overlay } from "../../networks.axiom"

Host node_a {
    networks = [overlay]
    description = "Always on."

    Cluster k3s {
        distribution = k3s
    }
}
`;
const beside = [
  { uri: uri("types.axiom"), text: types },
  { uri: uri("infra/networks.axiom"), text: 'import { Network } from "../types.axiom"\n\nNetwork overlay\n' },
  { uri: uri("infra/lab.axiom"), text: 'import { Site } from "../types.axiom"\n\nSite lab\n' },
  { uri: uri("infra/lab/pc.axiom"), text: 'import { Machine } from "../../types.axiom"\n\nMachine pc\n' },
  { uri: uri("infra/lab/pc/node-a.axiom"), text: host },
];
const zone = 'import { Zone } from "./types.axiom"\n\nZone infra\n';

test("a zone is drawn with everything its folder holds, and a field that names an instance is an arrow", () => {
  const h = hierarchyOf(uri("infra.axiom"), zone, beside);
  const boxes = boxesOf(h.parts);
  assert.deepEqual([...boxes.keys()], ["infra", "infra.lab", "infra.lab.pc", "infra.lab.pc.node_a", "infra.lab.pc.node_a.k3s", "infra.overlay"]);
  assert.equal(boxes.get("infra.lab.pc.node_a").type, "Host");
  assert.equal(boxes.get("infra.lab.pc.node_a").description, "Always on.");
  // `distribution = k3s` names a member of Distribution, not the cluster called k3s.
  assert.deepEqual(h.links.map(l => [l.from, l.field, l.to, l.outside]), [["infra.lab.pc.node_a", "networks", "infra.overlay", false]]);
  assert.deepEqual(linkFields(h.links), ["networks"]);
  assert.equal(drawnLinks(h.links, new Set()).length, 1);
  assert.equal(drawnLinks(h.links, new Set(["networks"])).length, 0);
});

test("the box at the caret is the innermost one whose block holds it", () => {
  // What it stands inside is named as far as the files above it are read.
  assert.deepEqual(hierarchyOf(uri("infra/lab/pc/node-a.axiom"), host, beside).around, ["lab", "pc"]);
  const h = hierarchyOf(uri("infra/lab/pc/node-a.axiom"), host, [...beside, { uri: uri("infra.axiom"), text: zone }]);
  assert.deepEqual(h.around, ["infra", "lab", "pc"]);
  const at = text => ({ uri: uri("infra/lab/pc/node-a.axiom"), at: host.indexOf(text) });
  assert.equal(partAt(h.parts, at("distribution = k3s"))?.id, "infra.lab.pc.node_a.k3s");
  assert.equal(partAt(h.parts, at("networks = [overlay]"))?.id, "infra.lab.pc.node_a");
  assert.equal(partAt(h.parts, { uri: uri("elsewhere.axiom"), at: 10 }), null);
  // The network is not in this file's boxes: its arrow is text in the box.
  assert.deepEqual(h.links.map(l => [l.to, l.outside]), [["infra.overlay", true]]);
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
  const h = hierarchyOf(uri("infra/lab/pc/node-a.axiom"), host, beside);
  const ops = h.operations;
  assert.deepEqual(ops.map(op => [op.kind, op.id, op.inside]), [
    ["import", "import:0", null],
    ["import", "import:1", null],
    ["instance", "lab.pc.node_a", null],
    ["value", "value:node_a.networks", "lab.pc.node_a"],
    ["value", "value:node_a.description", "lab.pc.node_a"],
    ["instance", "lab.pc.node_a.k3s", "lab.pc.node_a"],
    ["value", "value:node_a.k3s.distribution", "lab.pc.node_a.k3s"],
  ]);
  // One chain per block: the file, the host, the cluster.
  assert.deepEqual(chains(ops), [
    ["import:0", "import:1"],
    ["import:1", "lab.pc.node_a"],
    ["value:node_a.networks", "value:node_a.description"],
    ["value:node_a.description", "lab.pc.node_a.k3s"],
  ]);
  // The caret in a value is the value, not the box around it.
  assert.equal(opAt(ops, host.indexOf("overlay]"))?.id, "value:node_a.networks");
  assert.equal(opAt(ops, host.indexOf("Cluster k3s"))?.id, "lab.pc.node_a.k3s");
  // `networks = [overlay]` reads the network: outside the boxes of this file,
  // by its name as far as the files above it are read.
  assert.deepEqual(ops[3].reads, ["overlay"]);
});

test("a box its type's `in` does not allow there carries the finding of check", () => {
  const sets = 'Site\nHost\nMachine {\n    in Site\n}\n';
  const text = 'import { Site, Host, Machine } from "./sets.axiom"\n\nSite lab {\n    Machine pc\n}\nHost h {\n    Machine wrong\n}\n';
  const boxes = boxesOf(hierarchyOf(uri("a.axiom"), text, [{ uri: uri("sets.axiom"), text: sets }]).parts);
  assert.equal(boxes.get("lab.pc").misplaced, null);
  assert.equal(boxes.get("h.wrong").misplaced, "A Machine stands in Site; wrong stands in a Host.");
});

test("a box is drawn by the show line of its type, with the icon its type or the instance names", () => {
  const types = "Host {\n    hostname: Text\n    icon: Icon = server\n}\nIcon server {\n    shape = body\n    Rect2 body { x = 4, y = 4, width = 16, height = 16 }\n}\nIcon laptop {\n    shape = lid\n    Rect2 lid { x = 2, y = 6, width = 20, height = 10 }\n}\nDestination\nDestination Boxes {\n    Host = '<b>$icon $name</b> <small>$hostname</small>$children'\n}\nshow Host = Boxes\n";
  const hosts = 'import { Host, laptop } from "./types.axiom"\n\nHost node_a {\n    hostname = "node-a"\n    Host inner\n}\nHost node_b {\n    hostname = "node-b"\n    icon = laptop\n}\n';
  const h = hierarchyOf(uri("hosts.axiom"), hosts, [{ uri: uri("types.axiom"), text: types }]);
  const boxes = boxesOf(h.parts);
  const pc = boxes.get("node_a");
  assert.match(pc.icon, /^<svg[\s\S]*width="16"/);
  assert.match(boxes.get("node_b").icon, /width="20"/);
  // The face is the show line's text with the icon in it; what stands inside
  // is a box of the diagram, not part of the face.
  assert.match(pc.face.shown, /^<b><svg[\s\S]*node_a<\/b> <small>node-a<\/small>$/);
  assert.equal(boxes.get("node_a.inner").type, "Host");
  // An icon is never an arrow.
  assert.deepEqual(h.links, []);
});

test("a box whose type has no show line keeps the face of the page", () => {
  const h = hierarchyOf(uri("infra.axiom"), zone, beside);
  assert.equal(boxesOf(h.parts).get("infra").face, null);
  assert.equal(boxesOf(h.parts).get("infra").icon, null);
});

test("a draft is drawn as it is written", () => {
  const h = hierarchyOf(uri("d.axiom"), "@draft\nHost\nHost node_a\n", []);
  assert.deepEqual(h.operations.map(op => `${op.kind} ${op.name}`), ["set Host", "instance node_a"]);
  assert.deepEqual([...boxesOf(h.parts).keys()], ["node_a"]);
});
