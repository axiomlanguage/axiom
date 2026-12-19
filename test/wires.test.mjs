// What the editor draws on top of the text (web/src/wires.ts): the wiring,
// the ghost lines and the folds of the focus, from the marks the core gives.
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const root = new URL("../", import.meta.url).pathname;
const { loadCore, checkAll, stampOf } = await import(`${root}out/web/core.js`);
const { members, wires, ghostsOf, ghostLines, ghostAt, choiceAt, focusOf, crumb, memberOf } = await import(`${root}out/web/wires.js`);
const { tree } = await import(`${root}out/web/picture.js`);

// core.ts loads the core with fetch; here it gets the file.
const bytes = readFileSync(`${root}out/src/axiom_core.wasm`);
globalThis.fetch = async () => new Response(bytes, { headers: { "content-type": "application/wasm" } });
await loadCore("axiom_core.wasm");

const text = readFileSync(`${root}examples/routes.axiom`, "utf8");
const { routes, outline } = checkAll("file:///routes.axiom", text);
const lines = text.split("\n");
const starts = [0];
for (let i = 0; i < text.length; i++) if (text[i] === "\n") starts.push(i + 1);
const lineOf = offset => { let line = 0; while (line + 1 < starts.length && starts[line + 1] <= offset) line++; return line; };
const lineWith = part => lines.findIndex(line => line.includes(part));

test("a member has one colour on every place it is written, and none in a comment", () => {
  const names = members(routes, text);
  for (const name of ["hdmi", "usbC", "aux", "usbA", "picture", "sound", "data", "shown", "ignored"]) assert.ok(names.has(name), name);
  const found = wires(text, names);
  const usbC = found.filter(w => w.name === "usbC");
  assert.deepEqual([...new Set(usbC.map(w => w.index))], [names.get("usbC")]);
  // The set that names it, its case in Signal.kind, its case in Hub.route and the call that passes it on.
  assert.deepEqual(usbC.map(w => lineOf(w.from)), [lineWith("Port = {"), lineWith("usbC => picture"), lineWith("usbC => {"), lineWith("match kind(usbC)")]);
  for (const w of found) assert.equal(text.slice(w.from, w.to), w.name);
  // `usbA has no case yet` is a comment: the word in it is not wired.
  assert.ok(!found.some(w => lineOf(w.from) === lineWith("usbA has no case yet")));
  assert.equal(memberOf("3:usbA"), "usbA");
});

test("wire positions use identifier tokens and preserve UTF-16 offsets", () => {
  const text = `"🙂 red" 'red' // red
red weiß weiß2 redder "red" red`;
  const names = new Map([["red", 1], ["weiß", 2]]);
  const list = wires(text, names);
  assert.deepEqual(list.map(w => w.name), ["red", "weiß", "red"]);
  for (const w of list) assert.equal(text.slice(w.from, w.to), w.name);
  assert.equal(wires(text, new Map([["redder", 3]]))[0].from, text.indexOf("redder"));
});

test("a missing case is a ghost line under the last case of its body", () => {
  const ghosts = ghostLines(lines, starts, ghostsOf(routes));
  const route = ghosts.find(g => g.name === "usbA");
  assert.ok(route, "Hub.route misses usbA");
  // Under `aux => ignored`, the last case of route, written as deep as its cases.
  assert.equal(route.after, lineWith("aux => ignored"));
  assert.equal(route.indent, 12);
  const inner = ghosts.find(g => g.name === "sound");
  assert.ok(inner, "the match on kind(usbC) misses sound");
  assert.equal(inner.after, lineWith("data => return ignored"));
  assert.equal(inner.indent, 20);
  // Tab inside the match completes the match, outside it the body of route.
  assert.equal(ghostAt(ghosts, lineWith("picture => return shown")).name, "sound");
  assert.equal(ghostAt(ghosts, lineWith("hdmi => shown")).name, "usbA");
  assert.equal(ghostAt(ghosts, lineWith("save: Draft")), null);
});

test("a case that ends in a block takes the ghost line after its closing line", () => {
  const moved = text.replace("            aux => ignored\n", "");
  const result = checkAll("file:///routes.axiom", moved);
  const movedLines = moved.split("\n"), movedStarts = [0];
  for (let i = 0; i < moved.length; i++) if (moved[i] === "\n") movedStarts.push(i + 1);
  const ghosts = ghostLines(movedLines, movedStarts, ghostsOf(result.routes));
  const open = ghosts.filter(g => g.indent === 12).map(g => g.name);
  assert.deepEqual(open, ["aux", "usbA"]);
  // The last case is `usbC => { … }`: the ghosts follow the line that closes it.
  const after = ghosts.find(g => g.name === "aux").after;
  assert.equal(movedLines[after].trim(), "}");
  assert.equal(movedLines[after].length - movedLines[after].trimStart().length, 12);
});

test("a value of a set offers its members: open until one is chosen", () => {
  const ghosts = ghostsOf(routes);
  const spare = choiceAt(ghosts, starts, lineWith("spare: Port"));
  assert.deepEqual([spare.open, spare.names], [true, ["hdmi", "usbC", "aux", "usbA"]]);
  const plugged = choiceAt(ghosts, starts, lineWith("plugged: Port = hdmi"));
  assert.deepEqual([plugged.open, plugged.names], [false, ["hdmi", "usbC", "aux", "usbA"]]);
  assert.equal(choiceAt(ghosts, starts, lineWith("hdmi => shown")), null);
});

test("the focus folds the parts beside the one at the caret, or shows it alone", () => {
  const node = tree(outline, text.length);
  const caret = starts[lineWith("hdmi => shown")];
  const one = focusOf(node, caret, 1, lineOf);
  assert.equal(one.part.path, "Desk.Hub");
  assert.deepEqual(one.folds.map(f => crumb(f.path)), ["Desk > setup", "Desk > Signal", "Desk > Keep"]);
  assert.deepEqual(one.folds.find(f => f.path === "Desk.Signal").state, "stateless");
  for (const fold of one.folds) assert.ok(fold.to > fold.from && !(fold.from <= lineOf(caret) && lineOf(caret) <= fold.to));
  const two = focusOf(node, caret, 2, lineOf);
  assert.deepEqual(two.only, [lineWith("namespace Hub {"), lineWith("namespace Keep {") - 2]);
  assert.equal(two.folds.length, 0);
  // At the top of the file there is no part: nothing folds.
  assert.deepEqual(focusOf(node, 0, 1, lineOf), { part: null, folds: [], only: null });
  assert.deepEqual(focusOf(node, caret, 0, lineOf), { part: null, folds: [], only: null });
});

test("stamp fields respect quoted escapes and UTF-16 spans at digest boundaries", () => {
  for (const n of [0, 1, 55, 56, 63, 64, 65, 119, 120, 127, 128, 129, 1024]) {
    const body = "a".repeat(n);
    const sum = createHash("sha256").update(body).digest("hex");
    const line = '@approved by old "b\\y" "Zürich 😺" hash "sha256:' + sum.slice(0, 8).toUpperCase() + '" sig ""\t';
    const read = stampOf("\uFEFF" + line + "\r\n" + body);
    assert.equal(read.body, sum);
    assert.equal(read.end, line.length);
    assert.equal(read.by, "Zürich 😺");
    assert.equal(read.sig, "");
    assert.equal(read.state, "unverified");
  }
  const partial = stampOf('@approved commit "é\\😺 \\hashat \t\nraw');
  assert.equal(partial.commit, "é😺 hashat");
  assert.equal(partial.state, "unreadable");
  assert.equal(stampOf("@approved hash sha256:00000000z\n").state, "unreadable");
});

test("the stamp of a file names the text under it, through the core in the page", () => {
  const body = "Port = {a, b}\n";
  assert.equal(stampOf(body).state, "none");
  const hash = stampOf(`@approved\n${body}`).body;
  assert.match(hash, /^[0-9a-f]{64}$/);
  const line = `@approved by "sam" at 2026-12-06T08:14Z commit "8107d60" hash "sha256:${hash.slice(0, 8)}" sig "c2lnbmVk"`;
  const read = stampOf(`${line}\n${body}`);
  // The hash fits; no signer exists yet, so the page never says approved.
  assert.equal(read.state, "unverified");
  assert.equal(read.by, "sam");
  assert.equal(read.end, line.length);
  assert.equal(stampOf(`${line}\n${body}x: Port = a\n`).state, "changed");
});

test("a set of combinations: open ones are ghost lines, what two cases take is named, its members are wired", () => {
  const text = readFileSync(`${root}examples/combinations.axiom`, "utf8");
  const { routes, findings } = checkAll("file:///combinations.axiom", text);
  const lines = text.split("\n"), starts = [0];
  for (let i = 0; i < text.length; i++) if (text[i] === "\n") starts.push(i + 1);
  const lineWith = part => lines.findIndex(line => line.includes(part));
  const lineOf = offset => { let line = 0; while (line + 1 < starts.length && starts[line + 1] <= offset) line++; return line; };
  // Nothing in the file is an error, and `of` and the members of a combination are no missing references.
  assert.deepEqual(findings.filter(f => f.severity === "error" || f.code === "missing-reference"), []);
  // look takes each of the six once: no note on it. odd leaves one open and takes one twice.
  const notes = routes.filter(r => r.code === "route" && r.message).map(r => [lineOf(r.start), r.message]);
  assert.deepEqual(notes, [
    [lineWith("odd: 2 of Color"), "open: white + black; twice: red + red"],
    // The value that is not chosen yet: open between all six (the editor shows them as its ghost).
    [lineWith("back: Paws"), "open: white + white, white + black, white + red, black + black, black + red, red + red"],
  ]);
  const ghosts = ghostLines(lines, starts, ghostsOf(routes));
  // Under the last case of odd, the second body that ends in `red => loud`.
  const last = lines.findIndex((line, i) => i > lineWith("red => loud") && line.includes("red => loud"));
  assert.deepEqual(ghosts.map(g => [g.name, g.after]), [["white + black", last]]);
  // The case of a combination is the property that takes it.
  const look = routes.filter(r => r.code === "route" && r.severity === "wired" && lineOf(r.start) === lineWith("same, not red => plain")).map(r => memberOf(r.key));
  assert.deepEqual(look, ["white + white", "black + black"]);
  // A value: one combination chosen, or open between all six.
  const choices = ghostsOf(routes);
  const back = choiceAt(choices, starts, lineWith("back: Paws"));
  assert.deepEqual([back.open, back.names.length, back.names[1]], [true, 6, "white + black"]);
  assert.equal(choiceAt(choices, starts, lineWith("front: Paws")).open, false);
  // The members of the combinations are wired like the members of any set.
  const names = members(routes, text);
  for (const name of ["white", "black", "red", "plain", "mixed", "loud"]) assert.ok(names.has(name), name);
  assert.ok(!names.has("same") && !names.has("not"));
});
