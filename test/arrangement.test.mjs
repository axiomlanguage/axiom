// How the text and the picture stand (web/src/arrangement.ts,
// docs/sketch/54-arrangement.axiom): the five arrangements, where the page
// starts, the line between the two and the tabs.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const root = new URL("../", import.meta.url).pathname;
const { ARRANGEMENTS, arrangementOf, startingArrangement, dividerOf, stepOf, clampedRoom, sideAfterPicture } = await import(`${root}out/web/arrangement.js`);

test("the three arrangements are the members of Arrangement in the page's description and its parts", () => {
  assert.deepEqual([...ARRANGEMENTS], ["beside", "below", "tabs"]);
  for (const file of ["web/editor.axiom", "web/parts.axiom", "docs/sketch/54-arrangement.axiom"]) {
    assert.match(readFileSync(`${root}${file}`, "utf8"), /Arrangement = \{beside, below, tabs\}/, file);
  }
  // The settings have an icon for each (docs/sketch/63-ways.axiom); the bar of the picture none, and the tabs of the bar.
  const app = readFileSync(`${root}web/src/app.ts`, "utf8");
  for (const a of ARRANGEMENTS) assert.match(app, new RegExp(`\\["${a}", "${a[0].toUpperCase() + a.slice(1)}"\\]`), a);
  const page = readFileSync(`${root}web/index.html`, "utf8");
  assert.doesNotMatch(page, /data-arrangement=/);
  assert.match(page, /data-side="text"/);
  assert.match(page, /data-side="picture"/);
  // None has a look of its own: each says where the picture's tab goes in the room (test/room.test.mjs).
  const css = readFileSync(`${root}web/style.css`, "utf8");
  assert.doesNotMatch(css, /\[data-arrangement=/);
});

test("the page starts in what this browser kept, else in what the description says, else beside", () => {
  assert.equal(startingArrangement("tabs", "below"), "tabs");
  assert.equal(startingArrangement(null, "below"), "below");
  assert.equal(startingArrangement("sideways", "below"), "below");
  assert.equal(startingArrangement(undefined, 7), "beside");
  assert.equal(arrangementOf("Tabs"), null);
});

test("a browser that kept one of the two arrangements there were before starts in the one it became", () => {
  assert.equal(arrangementOf("stacked"), "below");
  assert.equal(arrangementOf("toggle"), "tabs");
  assert.equal(startingArrangement("toggle", "beside"), "tabs");
});

test("the line is dragged sideways beside the text, up and down below it, and is not there otherwise", () => {
  assert.equal(dividerOf("beside"), "vertical");
  assert.equal(dividerOf("below"), "horizontal");
  assert.equal(dividerOf("tabs"), null);
  // The key that moves the line towards the text gives the picture more room.
  assert.deepEqual(["ArrowLeft", "ArrowRight", "ArrowUp"].map(k => stepOf("beside", k)), [24, -24, 0]);
  assert.deepEqual(["ArrowUp", "ArrowDown", "ArrowLeft"].map(k => stepOf("below", k)), [24, -24, 0]);
  assert.equal(stepOf("tabs", "ArrowLeft"), 0);
  // The picture keeps its least, and leaves the text its least.
  assert.equal(clampedRoom(50, 900, 120, 160), 120);
  assert.equal(clampedRoom(850, 900, 120, 160), 740);
  assert.equal(clampedRoom(300.4, 900, 120, 160), 300);
});

test("in tabs, showing the picture brings it to the front and hiding it leaves the text", () => {
  assert.equal(sideAfterPicture("tabs", true, "text"), "picture");
  assert.equal(sideAfterPicture("tabs", false, "picture"), "text");
  assert.equal(sideAfterPicture("beside", true, "text"), "text");
});

const { flowPlaces } = await import(`${root}out/web/flow-places.js`);
const step = (id, ...ends) => ({ id, ports: ends.map(to => ({ to, open: to === null })) });

test("the flow goes down in port order, even if the steps are listed out of order", () => {
  const nodes = [
    step("handle", "charge"), step("ship", "result"), step("result"), step("waiting"),
    step("reserve", "ship", "waiting"), step("charge", "refused", "reserve"), step("refused"),
  ];
  const { width, height, places, outlets } = flowPlaces({ nodes });
  const at = id => places.get(id);
  assert.equal(outlets.size, 0);
  assert.equal(places.size, nodes.length);
  assert.deepEqual([width, height], [468, 462]);
  assert.deepEqual(at("handle"), { x: 129, y: 12, width: 132, height: 42 });
  assert.equal(at("charge").x, at("handle").x);
  assert.equal(at("charge").x, (at("refused").x + at("reserve").x) / 2);
  assert.equal(at("reserve").x, (at("ship").x + at("waiting").x) / 2);
  assert.equal(at("ship").x + at("ship").width + 24, at("waiting").x);
  for (const node of nodes) {
    const here = at(node.id);
    for (const port of node.ports) assert.equal(at(port.to).y, here.y + here.height + 57);
  }
});

test("each open branch keeps a distinct target, including a single unwired output", () => {
  const root = step("first", "second", null, "missing"), second = step("second", null);
  const { places, outlets, width, height } = flowPlaces({ nodes: [root, second] });
  assert.deepEqual([places.size, outlets.size, width, height], [2, 3, 468, 264]);
  assert.equal(outlets.get(second.ports[0]).x, places.get("second").x);
  assert.equal(outlets.get(second.ports[0]).y, 210);
  assert.equal(outlets.get(root.ports[1]).x, 168);
  assert.equal(outlets.get(root.ports[2]).x, 324);
});

test("a shared end, a back edge and a disconnected step each keep a single place", () => {
  const nodes = [step("first", "a", "b"), step("a", "end"), step("b", "end"), step("end", "first"), step("apart")];
  const { places, width, height } = flowPlaces({ nodes });
  assert.equal(places.size, nodes.length);
  for (const [id, a] of places) {
    assert.ok(a.x >= 12 && a.y >= 12 && a.x + a.width + 12 <= width && a.y + a.height + 12 <= height);
    for (const [other, b] of places) {
      if (id !== other && a.y === b.y) assert.ok(Math.abs(a.x - b.x) >= a.width + 24);
    }
  }
  assert.equal(places.get("apart").y, 12);
  assert.deepEqual(flowPlaces({ nodes: [] }), { width: 0, height: 0, places: new Map(), outlets: new Map() });
});
