// The shell of the served editor: the tabs over the text (web/src/tabs.ts) and
// how the panels are arranged and kept (web/src/layout.ts).
import assert from "node:assert/strict";
import { test } from "node:test";

const root = new URL("../", import.meta.url).pathname;
const { TabSet, tabsKey } = await import(`${root}out/web/tabs.js`);
const { BOUNDS, clamp, fresh, readLayout, writeLayout } = await import(`${root}out/web/layout.js`);

const paths = set => set.tabs.map(tab => (tab.gone ? `${tab.path} (gone)` : tab.path));

test("a file opened gets a tab right of the shown one, and an open file keeps its place", () => {
  const set = new TabSet();
  set.open("a.axiom");
  set.open("b.axiom");
  set.open("a.axiom");
  set.open("c.axiom");
  assert.deepEqual(paths(set), ["a.axiom", "c.axiom", "b.axiom"]);
  assert.equal(set.current, "c.axiom");
  set.leave();
  assert.equal(set.current, "");
  set.open("d.axiom");
  assert.deepEqual(paths(set), ["a.axiom", "c.axiom", "b.axiom", "d.axiom"]);
});

test("closing a tab shows the one to its right, else to its left, and nothing when none is left", () => {
  const set = new TabSet();
  for (const path of ["a.axiom", "b.axiom", "c.axiom"]) set.open(path);
  set.open("b.axiom");
  assert.equal(set.close("b.axiom"), "c.axiom");
  assert.equal(set.current, "c.axiom");
  assert.equal(set.close("c.axiom"), "a.axiom");
  // Closing another tab than the shown one leaves the shown file.
  set.open("x.axiom");
  assert.equal(set.close("a.axiom"), "x.axiom");
  assert.equal(set.close("x.axiom"), null);
  assert.equal(set.current, "");
  assert.deepEqual(set.tabs, []);
});

test("a file gone from the folder keeps its tab, crossed out, until it comes back; a moved file takes its tab along", () => {
  const set = new TabSet();
  for (const path of ["places.axiom", "core/zones.axiom", "plan.axiom"]) set.open(path);
  set.open("places.axiom");
  set.present(["core/zones.axiom", "plan.axiom", "places/sites.axiom"]);
  assert.deepEqual(paths(set), ["places.axiom (gone)", "core/zones.axiom", "plan.axiom"]);
  set.rename("places.axiom", "places/sites.axiom");
  assert.deepEqual(paths(set), ["places/sites.axiom", "core/zones.axiom", "plan.axiom"]);
  assert.equal(set.current, "places/sites.axiom");
  set.markGone("plan.axiom", true);
  assert.deepEqual(paths(set), ["places/sites.axiom", "core/zones.axiom", "plan.axiom (gone)"]);
  set.present(["places/sites.axiom", "core/zones.axiom", "plan.axiom"]);
  assert.deepEqual(paths(set), ["places/sites.axiom", "core/zones.axiom", "plan.axiom"]);
  // A move onto a file that already has a tab leaves one tab.
  set.rename("core/zones.axiom", "plan.axiom");
  assert.deepEqual(paths(set), ["places/sites.axiom", "plan.axiom"]);
});

test("two tabs with one name say their folder", () => {
  const set = new TabSet();
  set.open("hosts/node-a.axiom");
  assert.equal(set.label("hosts/node-a.axiom"), "node-a.axiom");
  set.open("clusters/node-a.axiom");
  assert.equal(set.label("hosts/node-a.axiom"), "node-a.axiom · hosts");
  assert.equal(set.label("clusters/node-a.axiom"), "node-a.axiom · clusters");
});

test("the tabs are kept for each folder, and what the store holds cannot break them", () => {
  const set = new TabSet();
  for (const path of ["a.axiom", "sub/b.axiom"]) set.open(path);
  assert.notEqual(tabsKey("/one"), tabsKey("/two"));
  const back = TabSet.read(set.write(), ["a.axiom", "sub/b.axiom"]);
  assert.deepEqual(paths(back), ["a.axiom", "sub/b.axiom"]);
  assert.equal(back.current, "");
  // A kept tab whose file is not there any more is not brought back.
  assert.deepEqual(paths(TabSet.read(set.write(), ["a.axiom"])), ["a.axiom"]);
  for (const raw of [null, "", "{", "{}", "42", JSON.stringify([1, null, "a.axiom", "a.axiom", ""])]) {
    assert.deepEqual(paths(TabSet.read(raw, ["a.axiom"])), raw && raw.includes("a.axiom") ? ["a.axiom"] : []);
  }
});

test("the sizes and collapsed states of the panels are kept, within their bounds", () => {
  const layout = fresh();
  layout.sidebar = { size: 320, collapsed: false };
  layout.findings = { size: 140, collapsed: true };
  assert.deepEqual(readLayout(writeLayout(layout)), layout);
  // What the store holds cannot break the page: anything not a size or a yes/no is the description's.
  for (const raw of [null, "", "nonsense", "[]", JSON.stringify({ sidebar: { size: -4, collapsed: "yes" }, activity: { size: "big" }, findings: null })]) {
    assert.deepEqual(readLayout(raw), fresh());
  }
  assert.equal(clamp("sidebar", 20, 1600), BOUNDS.sidebar.least);
  assert.equal(clamp("sidebar", 5000, 1600), BOUNDS.sidebar.most);
  // In a narrow window a part takes at most its share of the room.
  assert.equal(clamp("sidebar", 600, 800), 400);
  assert.equal(clamp("findings", 50.6, 700), 51);
  assert.equal(clamp("findings", 900, 300), 210);
});
