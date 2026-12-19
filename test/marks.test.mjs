// Marks (crates/axiom-core/src/marks.rs, web/src/highlight.ts): what every
// word of a text is, which declaration a name points at, and what the page
// makes of it: the classes it colours with, the chain of names a value comes
// from, and the card of a name. The card and the cables themselves are drawn
// in web/src/trace.ts and looked at in a browser.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const root = new URL("../", import.meta.url).pathname;
const { loadCore, checkAll, draftView } = await import(`${root}out/web/core.js`);
const { cardOf, chain, classOf, fileAt, shift, shiftSpans, stepFrom, LINKS } = await import(`${root}out/web/highlight.js`);

// core.ts loads the core with fetch; here it gets the file.
const bytes = readFileSync(`${root}out/src/axiom_core.wasm`);
globalThis.fetch = async () => new Response(bytes, { headers: { "content-type": "application/wasm" } });
await loadCore("axiom_core.wasm");

const URI = "file:///marks.axiom";
const marked = text => checkAll(URI, text).marked;
const example = readFileSync(`${root}examples/solid.axiom`, "utf8");
/** The nth mark that covers exactly this word. */
const at = (found, text, word, nth = 0) => found.marks.filter(mark => text.slice(mark.from, mark.to) === word)[nth];

test("every word is what the reading says it is, in the order of the text", () => {
  const text = "// a note\nOrder = {small, large}\ncharge: Order -> {paid, declined} ! {Bank}\nnamespace Shop {\n    limit: Number = 3\n    title: Text = \"shop\"\n}\n";
  const found = marked(text);
  const kind = (word, nth) => at(found, text, word, nth)?.kind;
  assert.equal(kind("// a note"), "comment");
  assert.equal(kind("Order"), "set");
  assert.equal(kind("small"), "constant");
  assert.equal(kind("charge"), "function");
  assert.equal(kind("->"), "operator");
  assert.equal(kind("namespace"), "keyword");
  assert.equal(kind("Shop"), "namespace");
  assert.equal(kind("limit"), "field");
  assert.equal(kind("3"), "number");
  assert.equal(kind("\"shop\""), "string");
  for (let i = 1; i < found.marks.length; i++) assert.ok(found.marks[i].from >= found.marks[i - 1].to);
  for (const mark of found.marks) assert.ok(mark.to > mark.from);
});

test("a name that points at a declaration says which, and is drawn as one that points", () => {
  const found = marked(example);
  const declared = at(found, example, "hole"), points = at(found, example, "hole", 1);
  assert.equal(example.slice(points.from - 7, points.to), "part = hole");
  assert.equal(declared.declared, true);
  assert.ok(!points.declared);
  assert.equal(points.name, declared.name);
  const name = found.names[declared.name];
  assert.equal(name.path, "hole");
  assert.equal(name.kind, "instance");
  assert.equal(example.slice(name.start, name.end), "hole");
  // Its text ends inside its braces: what it is made of is written before `to`.
  assert.ok(example.slice(name.end, name.to).includes("radius = 2.6"));
  assert.ok(!example.slice(name.end, name.to).includes("Mirror"));
  assert.equal(classOf(declared), "c-variable def");
  assert.equal(classOf(points), "c-variable ref");
  assert.equal(classOf(at(found, example, "Cylinder")), "c-set");
  // A value that stands by itself is a name of the text, a value inside a part a field of it.
  assert.equal(classOf(at(found, example, "bracket")), "c-variable def");
  assert.equal(classOf(at(found, example, "radius")), "c-field def");
});

test("the chain of a name: what it is made of, and what that is made of in turn", () => {
  const found = marked(example);
  const bracket = found.names.findIndex(name => name.path === "bracket");
  const links = chain(found, bracket);
  const said = links.map(link => `${found.names[link.name].path}@${link.depth}`);
  // A shape is made of its material too: the plate names steel, the sleeve paint.
  assert.deepEqual(said, ["plate@1", "foot@1", "sleeve@1", "drilled@1", "bore@1", "slot@1", "steel@2", "paint@2", "holes@2", "hole@3"]);
  // Every cable starts at a place where that very name is written.
  for (const link of links) {
    const path = found.names[link.name].path;
    assert.equal(example.slice(link.from, link.from + path.length), path);
  }
  // The set a value has to be in is not where it comes from; a set is made of sets.
  const sets = "Small = {1, 2}\nLarge = {8, 9}\nSize = Small | Large\nside: Size = 2\n";
  const sized = marked(sets);
  assert.deepEqual(chain(sized, sized.names.findIndex(name => name.path === "side")), []);
  assert.deepEqual(chain(sized, sized.names.findIndex(name => name.path === "Size")).map(link => sized.names[link.name].path), ["Small", "Large"]);
  // A shape of numbers only has nothing to follow; one that names a material is made of it.
  assert.deepEqual(chain(found, found.names.findIndex(name => name.path === "hole")), []);
  assert.deepEqual(chain(found, found.names.findIndex(name => name.path === "plate")).map(link => found.names[link.name].path), ["steel"]);
  // A part that only holds others is not followed, and no chain is longer than its limit.
  const held = "namespace Shop {\n    a: Number = 1\n    b: Number = -> a\n}\n";
  const shop = marked(held);
  assert.deepEqual(chain(shop, shop.names.findIndex(name => name.path === "Shop")), []);
  const many = Array.from({ length: 40 }, (_, i) => `v${i}: Number = 1`).join("\n") + `\nall: Solid = ${Array.from({ length: 40 }, (_, i) => `v${i}`).join(" | ")}\n`;
  const long = marked(many);
  assert.equal(chain(long, long.names.findIndex(name => name.path === "all")).length, LINKS);
});

test("the card of a name: what it is, where it stands, its line and its doc", () => {
  const found = marked(example);
  const drilled = found.names.find(name => name.path === "drilled");
  assert.deepEqual(cardOf(drilled, example), { kind: "instance", path: "drilled", where: `line ${example.slice(0, drilled.start).split("\n").length}`, line: "Mirror drilled", doc: "" });
  const text = "save: Draft -> {saved} {\n    doc \"Writes the draft.\"\n}\nDraft = {a}\nx: Draft = a\n";
  const said = marked(text);
  const save = said.names.find(name => name.path === "save");
  const card = cardOf(save, text);
  assert.equal(card.kind, "function");
  assert.equal(card.where, "line 1");
  if (save.doc) assert.equal(card.doc, "Writes the draft.");
  // A name of another file says the file and nothing of this text.
  assert.deepEqual(cardOf({ path: "Other.x", kind: "value", start: 0, end: 1, to: 1, uri: "file:///a/other%20one.axiom" }, text), { kind: "value", path: "Other.x", where: "other one.axiom", line: "", doc: "" });
});

test("marks are carried over a change until the text is read again", () => {
  const before = "a: Number = 1\nb: Number = 2\n", after = "a: Number = 1\n\nb: Number = 2\n";
  const found = marked(before);
  const moved = shift(found.marks, before, after);
  const b = moved.find(mark => after.slice(mark.from, mark.to) === "b");
  assert.equal(b.kind, at(found, before, "b").kind);
  assert.equal(shift(found.marks, before, before), found.marks);
});

test("a draft is coloured as the text it would be, and its first line is a decorator", () => {
  const text = "@draft\nOrder = {small, large}\nfirst: Order = small\n";
  const found = draftView(URI, text).marked;
  assert.deepEqual(found.marks[0], { from: 0, to: 6, kind: "decorator" });
  assert.equal(at(found, text, "Order").kind, "set");
  assert.equal(at(found, text, "small", 1).kind, "constant");
});

test("findings move with the text typed before the check: after the change by its length, inside it to its start", () => {
  const before = "a = 1\nb = 2\n", after = "a = 123\nb = 2\n";
  const spans = [{ start: 0, end: 1 }, { start: 4, end: 5 }, { start: 6, end: 7 }];
  assert.deepEqual(shiftSpans(spans, before, after), [{ start: 0, end: 1 }, { start: 4, end: 5 }, { start: 8, end: 9 }]);
  assert.deepEqual(shiftSpans([{ start: 2, end: 9 }], "abcdefghij", "abXj"), [{ start: 2, end: 3 }]);
  assert.equal(shiftSpans(spans, before, before), spans);
});

test("Cmd/Ctrl and a click follow a name of another file through its import, and the path of an import opens its file", () => {
  const gauge = { uri: "file:///dir/gauge.axiom", text: "Reading {\n    level: Number = 0\n}\n" };
  const text = "import { Reading } from \"./gauge.axiom\"\nReading boiler {\n    level = 7\n}\nlater = boiler\n";
  const found = checkAll("file:///dir/boiler.axiom", text, [gauge]).marked;
  const [file] = found.files;
  assert.equal(text.slice(file.start, file.end), "./gauge.axiom");
  assert.equal(file.uri, gauge.uri);
  assert.equal(fileAt(found.files, text.indexOf("gauge")), file);
  assert.equal(fileAt(found.files, text.indexOf("boiler")), undefined);
  const bound = at(found, text, "Reading", 0), used = at(found, text, "Reading", 1);
  // The name used goes to the import it comes in by, in this text.
  assert.deepEqual(stepFrom(found, used.from), { start: bound.from, end: bound.to, to: "import" });
  // The name in the import goes on into the other file, to its declaration.
  const into = stepFrom(found, bound.from);
  assert.equal(into.uri, gauge.uri);
  assert.equal(gauge.text.slice(into.start, into.end), "Reading");
  // A name of this text goes to its declaration here.
  const later = at(found, text, "boiler", 1);
  assert.deepEqual(stepFrom(found, later.from), { start: text.indexOf("boiler"), end: text.indexOf("boiler") + 6, to: "declaration" });
});
