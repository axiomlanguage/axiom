// The room of the editor as panels with tabs (web/src/room.ts,
// docs/sketch/67-panels.axiom): splits in rows and columns, a group of tabs
// at each end, kept for each folder.
import assert from "node:assert/strict";
import { test } from "node:test";

const root = new URL("../", import.meta.url).pathname;
const R = await import(`${root}out/web/room.js`);
const { PICTURE, fileTab } = R;
const a = fileTab("a.axiom"), b = fileTab("b.axiom"), c = fileTab("c.axiom");

/** The room as words: `[a b*]` a group (the tab in front starred, the focused group with `!`), `row(…)` and `column(…)` splits. */
const words = room => {
  const say = part => part.kind === "group"
    ? `${part.id === room.focused ? "!" : ""}[${part.tabs.map(t => (t.startsWith("file:") ? t.slice(5, -6) : "pic") + (t === part.active ? "*" : "")).join(" ")}]`
    : `${part.direction}(${part.parts.map(say).join(" ")})`;
  return say(room.root);
};

test("a tab dropped on an edge splits the group to that side; on the middle it moves there", () => {
  let room = R.single([a, b, c], b);
  assert.equal(words(room), "![a b* c]");
  const first = room.focused;
  room = R.split(room, first, "right", c, first);
  assert.equal(words(room), "row([a b*] ![c*])");
  const second = room.focused;
  room = R.split(room, second, "bottom", a, first);
  assert.equal(words(room), "row([b*] column([c*] ![a*]))");
  // Back into the first group: the empty one is gone, and the column is one group again.
  room = R.move(room, room.focused, a, first, 0);
  assert.equal(words(room), "row(![a* b] [c*])");
  // The only tab of a group split out of itself changes nothing.
  assert.equal(words(R.split(room, second, "left", c, second)), words(room));
});

test("Split right of the file in front shows it in both; closing one keeps the other", () => {
  let room = R.single([a, b], a);
  room = R.split(room, room.focused, "right", a);
  assert.equal(words(room), "row([a* b] ![a*])");
  room = R.close(room, room.focused, a);
  assert.equal(words(room), "![a* b]");
  assert.equal(words(R.closeEverywhere(R.split(room, room.focused, "right", b), b)), "![a*]");
});

test("closing the tab in front shows the one beside it, and a tab within its row takes another place", () => {
  let room = R.single([a, b, c], b);
  room = R.close(room, room.focused, b);
  assert.equal(words(room), "![a c*]");
  const row = R.single([a, b, c], a);
  assert.equal(words(R.move(row, row.focused, a, row.focused, 3)), "![b c a*]");
  assert.equal(words(R.move(row, row.focused, c, row.focused, 0)), "![c* a b]");
});

test("the picture stands where the arrangement says, and comes to the front where it is", () => {
  assert.equal(words(R.startingRoom([a, b], a, true, "beside")), "row(![a* b] [pic*])");
  assert.equal(words(R.startingRoom([a, b], a, true, "below")), "column(![a* b] [pic*])");
  // In the same group it comes after the tab in front.
  assert.equal(words(R.startingRoom([a, b], a, true, "tabs")), "![a pic* b]");
  assert.equal(words(R.startingRoom([a], a, false, "beside")), "![a*]");
  // Without a file the playground keeps its place beside the picture, also in tabs; closing the last file keeps it.
  assert.equal(words(R.startingRoom([], null, true, "tabs")), "row(![] [pic*])");
  const one = R.startingRoom([a], a, true, "beside");
  assert.equal(words(R.close(one, one.focused, a)), "row(![] [pic*])");
  const tabbed = R.startingRoom([a, b], a, true, "tabs"), behind = R.select(tabbed, tabbed.focused, a);
  assert.equal(words(R.placePicture(behind, "beside")), "![a pic* b]");
  // Selecting the picture leaves the focus with the text's group.
  const room = R.startingRoom([a], a, true, "beside"), pic = R.holding(room, PICTURE);
  assert.equal(R.select(room, pic.id, PICTURE).focused, room.focused);
});

test("the room is kept and read back with only the tabs that still are; a room that does not read is none", () => {
  const start = R.single([a, b, c], b);
  let room = R.split(start, start.focused, "right", PICTURE);
  // A group that is not there is not split.
  assert.equal(R.split(start, "none", "right", PICTURE), start);
  room = R.reshare(room, [], [3, 1]);
  const back = R.readRoom(R.writeRoom(room), tab => tab !== c);
  assert.equal(words(back), "row(![a b*] [pic*])");
  assert.deepEqual(back.root.shares, [0.75, 0.25]);
  for (const bad of [null, "", "{", "[]", '{"root":{"kind":"group","id":"g","tabs":["other:x"]}}']) assert.equal(R.readRoom(bad, () => true), null, String(bad));
  // A group named twice is read once.
  const twice = '{"root":{"kind":"split","direction":"row","parts":[{"kind":"group","id":"g","tabs":["file:a.axiom"]},{"kind":"group","id":"g","tabs":["file:b.axiom"]}],"shares":[1,1]},"focused":"g"}';
  assert.equal(words(R.readRoom(twice, () => true)), "![a*]");
});

test("the next group goes round, and a lone group has none", () => {
  const start = R.single([a, b], a);
  assert.equal(R.nextGroup(start, start.focused), null);
  const room = R.split(start, start.focused, "right", b, start.focused);
  assert.equal(R.nextGroup(room, room.focused).id, start.focused);
  assert.equal(R.nextGroup(room, start.focused).id, room.focused);
});

test("a group brought back from a split fills the room again", async t => {
  const { RoomView } = await import(`${root}out/web/roomview.js`);
  // Only the inline sizes matter here. The stylesheet sizes the root when flex is empty.
  const element = () => ({
    style: { flex: "" }, dataset: {}, children: [],
    classList: { add() {}, toggle() {} },
    append(...items) { this.children.push(...items); },
    replaceChildren(...items) { this.children = items; },
    setAttribute() {}, addEventListener() {},
  });
  const { document, ResizeObserver } = globalThis;
  t.after(() => Object.assign(globalThis, { document, ResizeObserver }));
  globalThis.document = { createElement: element };
  globalThis.ResizeObserver = class { observe() {} };
  const host = element();
  const view = new RoomView(host, { content: element });
  t.mock.method(view, "strip", () => {}); // Tab labels and icons need a browser.
  const start = R.startingRoom([a, b], b, true, "beside");
  const picture = R.holding(start, PICTURE);
  view.draw(start);
  const group = view.groupElement(start.focused);
  assert.equal(group.style.flex, "0.5 1 0");
  view.draw(R.move(start, picture.id, PICTURE, start.focused));
  assert.equal(host.children[0], group);
  assert.equal(group.style.flex, "");

  const below = R.reshare(R.split(start, start.focused, "bottom", b, start.focused), [0], [1, 3]);
  view.draw(below);
  assert.equal(group.style.flex, "0.25 1 0");
  view.draw(R.closeEverywhere(R.closeEverywhere(below, b), PICTURE));
  assert.equal(group.style.flex, "");
});
