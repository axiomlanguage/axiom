// Activity: what the page makes of what the server says happened in the folder
// (web/src/activity.ts, crates/axiom-cli/src/activity.rs).
import assert from "node:assert/strict";
import { test } from "node:test";

const root = new URL("../", import.meta.url).pathname;
const { EMPTY, KEPT, ago, block, caretAfter, freshFiles, freshLines, fromOf, fromSaid, likeness, closest, merge, movedTo, panelHtml, sizeOf } = await import(`${root}out/web/activity.js`);

let seq = 0;
const change = (path, more = {}) => ({ seq: ++seq, path, kind: "changed", at: 1000, via: "disk", by: [], version: `v${seq}`, first: 1, last: 1, added: 1, removed: 1, ...more });
const agent = (name, more = {}) => ({ id: name.toLowerCase(), name, for: "", doing: "", on: null, line: null, since: 0, heard: 1000, ...more });
const report = (more = {}) => ({ run: 1, now: 2000, seq, watched: true, agents: [], changes: [], ...more });

test("a report is laid onto what is known, and a server that started again starts the feed again", () => {
  const a = change("a.axiom"), b = change("b.axiom");
  let feed = merge(EMPTY, report({ changes: [a] }));
  feed = merge(feed, report({ changes: [a, b], agents: [agent("Echo")] }));
  assert.deepEqual(feed.changes.map(c => c.seq), [a.seq, b.seq]);
  assert.equal(feed.agents.length, 1);
  // The agents are those of the last report: one that left is gone.
  assert.equal(merge(feed, report()).agents.length, 0);
  const many = Array.from({ length: KEPT + 5 }, () => change("a.axiom"));
  assert.equal(merge(feed, report({ changes: many })).changes.length, KEPT);
  const again = merge(feed, report({ run: 2, seq: 1, changes: [{ ...a, seq: 1 }] }));
  assert.deepEqual(again.changes.map(c => c.seq), [1]);
  assert.equal(merge(feed, { ...report(), watched: false }).watched, false);
});

test("a span of time and the size of a change are said in a few signs", () => {
  assert.deepEqual([0, 4000, 12_000, 59_000, 60_000, 3_599_000, 7_200_000, 200_000_000].map(ago), ["now", "now", "12 s", "59 s", "1 min", "59 min", "2 h", "2 d"]);
  assert.equal(sizeOf(change("a", { added: 3, removed: 1 })), "+3 -1");
  assert.equal(sizeOf(change("a", { added: 0, removed: 2 })), "-2");
  assert.equal(sizeOf(change("a", { kind: "new" })), "new");
  assert.equal(sizeOf(change("a", { kind: "gone" })), "gone");
});

test("who a change is from is a fact only when it was saved through the editor", () => {
  const found = change("a", { by: ["Echo"] });
  assert.equal(fromOf(found, false), "Echo?");
  assert.match(fromSaid(found, false), /Found on disk\. Echo said to be on this file; nothing checks that\./);
  assert.equal(fromOf(change("a"), false), "on disk");
  assert.equal(fromOf(change("a", { via: "agent", by: ["Echo"] }), false), "Echo");
  assert.equal(fromOf(change("a", { via: "editor" }), true), "you");
  assert.equal(fromOf(change("a", { via: "editor" }), false), "a page");
});

test("the fresh lines of a file are where they stand in its newest text", () => {
  const first = change("a", { first: 10, last: 12, added: 3, removed: 0, at: 1000 });
  assert.deepEqual(freshLines([first], "a", 2000, 5000).map(r => [r.first, r.last]), [[10, 12]]);
  assert.deepEqual(freshLines([first], "b", 2000, 5000), []);
  assert.deepEqual(freshLines([first], "a", 9000, 5000), [], "after a while a line is not fresh any more");
  // Two lines written above move them down; a line taken away below leaves them.
  const above = change("a", { first: 2, last: 3, added: 2, removed: 0, at: 1500 });
  const below = change("a", { first: 20, last: 20, added: 0, removed: 1, at: 1600 });
  assert.deepEqual(freshLines([first, above, below], "a", 2000, 5000).map(r => [r.first, r.last]), [[12, 14], [2, 3]]);
  // What replaces them takes them away, and what the person wrote themself moves lines and marks none.
  const over = change("a", { first: 13, last: 13, added: 1, removed: 1, at: 1700, via: "editor" });
  const mine = c => c.via === "editor";
  assert.deepEqual(freshLines([first, above, below, over], "a", 2000, 5000, mine).map(r => [r.first, r.last]), [[2, 3]]);
  // A file that is new has no lines that changed.
  assert.deepEqual(freshLines([first, change("a", { kind: "new" })], "a", 2000, 5000), []);
});

test("the files someone else changed a moment ago are marked, a file that is gone is not", () => {
  const changes = [change("a", { at: 1000 }), change("b", { at: 1000, kind: "new" }), change("c", { at: 1000 }), change("c", { at: 1100, kind: "gone" }),
    change("d", { at: 1000, via: "editor" }), change("old", { at: 0 })];
  const marks = freshFiles(changes, 2000, 1500, c => c.via === "editor");
  assert.deepEqual([...marks], [["a", "changed"], ["b", "new"]]);
});

test("a caret stays in the text it is in when the text under it is replaced", () => {
  const old = ["a", "b", "c", "d"];
  assert.deepEqual(block(old, ["a", "x", "y", "c", "d"]), { start: 1, removed: 1, added: 2 });
  assert.deepEqual(block(old, old), { start: 4, removed: 0, added: 0 });
  // A change below leaves it, a change above takes it along, a change of its own line puts it at the end of what is new.
  assert.equal(caretAfter(old, ["a", "b", "c", "d", "e"], 1), 1);
  assert.equal(caretAfter(old, ["n", "m", "a", "b", "c", "d"], 2), 4);
  assert.equal(caretAfter(old, ["a", "c", "d"], 3), 2);
  assert.equal(caretAfter(old, ["a", "x", "y", "c", "d"], 1), 1);
  assert.equal(caretAfter(old, ["a", "d"], 2), 1);
  assert.equal(caretAfter(old, [""], 3), 0);
});

test("the panel shows the agents under the person each works for, and the newest changes first", () => {
  const feed = merge(EMPTY, report({
    agents: [agent("Echo", { for: "Sam", doing: "Writes <the> docs", on: "docs/a.axiom", line: 7 }), agent("Scout", { for: "Mia" }), agent("Lone")],
    changes: [change("docs/a.axiom", { first: 7, last: 9, added: 3, removed: 0, by: ["Echo"] }), change("b.axiom", { kind: "gone" })],
  }));
  const html = panelHtml(feed, () => false);
  const order = ["Mia", "Scout", "Sam", "Echo", "for nobody named", "Lone", "b.axiom", "a.axiom"].map(word => html.indexOf(`>${word}<`));
  assert.ok(order.every((at, i) => at >= 0 && (i === 0 || at > order[i - 1])), `${order}\n${html}`);
  // What an agent says is a text, never markup.
  assert.match(html, /Writes &lt;the&gt; docs/);
  assert.match(html, /<button type="button" class="agent" data-path="docs\/a\.axiom" data-line="7"/);
  assert.match(html, /<button type="button" class="change" data-path="docs\/a\.axiom" data-line="7" title="docs\/a\.axiom\nlines 7 to 9, \+3\nFound on disk\. Echo said/);
  assert.match(html, /<div class="change gone"/);
  assert.match(html, /<span class="from disk">Echo\?<\/span>/);
  // An agent may be on a file the editor does not show: its row says where and opens nothing.
  const code = panelHtml(merge(EMPTY, report({ agents: [agent("Echo", { on: "crates/core/src/parser.rs", line: 120 })] })), () => false, path => path.endsWith(".axiom"));
  assert.match(code, /<div class="agent" title="[^"]*\ncrates\/core\/src\/parser\.rs">.*<span class="where">parser\.rs:120<\/span>/);
  const empty = panelHtml(EMPTY, () => false);
  assert.match(empty, /No agent has said anything\./);
  assert.match(empty, /Nothing changed since the editor started\./);
  assert.match(panelHtml({ ...EMPTY, watched: false }, () => false), /more files than are looked at/);
  // The words are those of the page description.
  const words = { agents: "Agenten", changes: "Änderungen", nobody: "Niemand.", nothing: "Nichts.", unnamed: "ohne Person", tooMany: "Zu viele.", earlier: "früher" };
  assert.match(panelHtml(EMPTY, () => false, () => true, words), /<h2>Agenten.*Niemand\..*<h2>Änderungen<\/h2>.*Nichts\./s);
});

test("the open file that is gone is followed to the one new file with its text, else with its name", () => {
  const files = ["places/sites.axiom", "core/zones.axiom", "hardware/places.axiom", "devices/places.axiom"];
  const gone = change("places.axiom", { kind: "gone", version: "" });
  // Moved as it was: the new file has its very text.
  assert.equal(movedTo("places.axiom", "v-text", [gone, change("places/sites.axiom", { kind: "new", version: "v-text" }), change("core/zones.axiom", { kind: "new" })], files), "places/sites.axiom");
  // Moved into a folder with a changed import line: the one new file with its name.
  assert.equal(movedTo("places.axiom", "v-text", [gone, change("hardware/places.axiom", { kind: "new" }), change("core/zones.axiom", { kind: "new" })], files), "hardware/places.axiom");
  // Two new files with its name, or none: not one file, nothing is followed.
  assert.equal(movedTo("places.axiom", "v-text", [gone, change("hardware/places.axiom", { kind: "new" }), change("devices/places.axiom", { kind: "new" })], files), null);
  assert.equal(movedTo("places.axiom", "v-text", [gone, change("core/zones.axiom", { kind: "new" })], files), null);
  // A file that is not gone has not moved; a new file that is gone again from the list is not followed.
  assert.equal(movedTo("places.axiom", "v-text", [change("places/sites.axiom", { kind: "new", version: "v-text" })], files), null);
  assert.equal(movedTo("places.axiom", "v-text", [gone, change("old/places.axiom", { kind: "new", version: "v-text" })], files), null);
});

test("a file moved and changed is the new one that shares most of its lines", () => {
  const old = "import { Zone } from \"./sets.axiom\"\n\nZone private\nZone work\n\nSite home {\n    zone = private\n}\n";
  const moved = old.replace("./sets.axiom", "../core/zones.axiom");
  assert.equal(likeness(old, old), 1);
  assert.ok(likeness(old, moved) > 0.8);
  assert.equal(likeness(old, ""), 0);
  assert.equal(closest(old, [{ path: "core/zones.axiom", text: "Zone\n\nZone private\n" }, { path: "places/sites.axiom", text: moved }]), "places/sites.axiom");
  // Nothing close enough, or two as close: nothing is followed.
  assert.equal(closest(old, [{ path: "core/zones.axiom", text: "Zone\n" }]), null);
  assert.equal(closest(old, [{ path: "a/sites.axiom", text: moved }, { path: "b/sites.axiom", text: moved }]), null);
});
