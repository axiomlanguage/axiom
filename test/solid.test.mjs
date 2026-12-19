// Solids (web/src/solid.ts): what the page does with the tree of a solid the
// core reads from a text (crates/axiom-core/src/solid.rs). How far a point is
// from a solid is held against sizes one can check by hand; the shader that
// asks the same of the graphics card is read here only for its shape, and is
// looked at in a browser.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const root = new URL("../", import.meta.url).pathname;
const { loadCore, solidsOf, checkAll } = await import(`${root}out/web/core.js`);
const { distance, program, cast, whole, frame, rayAt, sized, shownOf, solidAt, litOf, turned, HALF, parameterAt, dimensionOf } = await import(`${root}out/web/solid.js`);
const { sliderRange } = await import(`${root}out/web/model-embeds.js`);

// core.ts loads the core with fetch; here it gets the file.
const bytes = readFileSync(`${root}out/src/axiom_core.wasm`);
globalThis.fetch = async () => new Response(bytes, { headers: { "content-type": "application/wasm" } });
await loadCore("axiom_core.wasm");

const URI = "file:///solid.axiom";
const example = readFileSync(`${root}examples/solid.axiom`, "utf8");
const read = text => solidsOf(URI, text);
const named = (found, name) => found.solids.find(solid => solid.name === name);
const near = (a, b, by = 1e-9) => assert.ok(Math.abs(a - b) <= by, `${a} is not ${b}`);

test("the example reads without a finding and builds up to its last solid", () => {
  assert.deepEqual(checkAll(URI, example).findings, []);
  const found = read(example);
  assert.deepEqual(found.solids.map(solid => solid.name), ["plate", "hole", "holes", "drilled", "sleeve", "bore", "foot", "slot", "bracket"]);
  const bracket = shownOf(found, null);
  assert.equal(bracket.name, "bracket");
  assert.equal(bracket.made, "set");
  assert.deepEqual(bracket.notes, []);
  assert.deepEqual(bracket.low, [-40, -25, -3]);
  assert.deepEqual(bracket.high, [40, 25, 31]);
  assert.equal(sized(bracket), "80 × 50 × 34");
  // Every shape it is made of is an instance of the text.
  assert.deepEqual(bracket.ids.map(id => found.sources[id].name).sort(), ["bore", "foot", "hole", "plate", "sleeve", "slot"]);
  for (const source of found.sources) assert.equal(example.slice(source.start, source.end), source.name);
  // A person who chose a solid sees that one.
  assert.equal(shownOf(found, "hole").name, "hole");
  assert.equal(shownOf(found, "gone").name, "bracket");
});

test("a dotted size follows its source and the editor can select the exact parameter", () => {
  const text = `Cylinder sleeve {
    radius = 14
    high = 34
    along = y
    z = 17
}
Cylinder bore {
    radius = sleeve.radius
    high = 40
    along = y
    z = 17
}
bracket: Solid = sleeve \\ bore
`;
  const found = read(text), bore = named(found, "bore"), bracket = named(found, "bracket");
  assert.ok(bracket.tree);
  assert.deepEqual(bore.notes, []);
  const field = parameterAt(bore, text.indexOf("sleeve.radius"));
  assert.equal(text.slice(field.start, field.end), "radius = sleeve.radius");
  assert.equal(text.slice(field.value_start, field.value_end), "sleeve.radius");
  assert.equal(field.number, null, "a slider must not replace a reference");
  assert.deepEqual(litOf(found, bracket, field.start), bore.ids);
  const [a, b] = dimensionOf(bracket.tree, bore.ids[0], field.name);
  near(Math.hypot(...b.map((n, i) => n - a[i])), 14);
  near(a[1], 20);
  near(a[2], 17);
});

test("an annotated numeric parameter exposes only the allowed slider stops", () => {
  const text = `Height = {10, 14, 18}
Box foot {
    wide = 28
    deep = 34
    high: Height = 14
    z = 10
}
`;
  const found = read(text), foot = named(found, "foot");
  assert.ok(foot.tree);
  const field = parameterAt(foot, text.indexOf("high:"));
  assert.deepEqual(field.choices, [10, 14, 18]);
  assert.equal(field.number, 14);
  assert.deepEqual(litOf(found, foot, field.start), foot.ids);
  const invalid = checkAll(URI, text.replace('high: Height = 14', 'high: Height = 15'));
  assert.ok(invalid.findings.some(f => f.code === 'invalid-value'));
  const range = sliderRange(field);
  assert.deepEqual([range.min, range.max, range.value], [0, 2, 1]);
  assert.deepEqual([range.read(0), range.read(1), range.read(2)], [10, 14, 18]);
  assert.equal(sliderRange({ ...field, number: null }), undefined);
  assert.equal(sliderRange({ ...field, choices: [] }), undefined);
});

test("how far a point is from a shape, below zero inside it", () => {
  const found = read(`Box b {\n  wide = 80\n  deep = 50\n  high = 6\n}\nBall s {\n  radius = 5\n  x = 100\n}\nCylinder c {\n  radius = 4\n  high = 10\n  along = x\n}\nCone k {\n  radius = 6\n  top = 0\n  high = 8\n}\n`);
  const [b, s, c, k] = ["b", "s", "c", "k"].map(name => named(found, name).tree);
  near(distance(b, [0, 0, 0])[0], -3);
  near(distance(b, [0, 0, 10])[0], 7);
  near(distance(b, [43, 29, 0])[0], 5);
  near(distance(s, [108, 0, 0])[0], 3);
  near(distance(s, [100, 0, 0])[0], -5);
  // Laid along x: its ends are at x = -5 and 5, its wall four from the axis.
  near(distance(c, [8, 0, 0])[0], 3);
  near(distance(c, [0, 0, 6])[0], 2);
  near(distance(c, [0, 0, 0])[0], -4);
  // A cone that ends in a point: its tip is at z = 4.
  near(distance(k, [0, 0, 4])[0], 0);
  near(distance(k, [0, 0, 6])[0], 2);
  near(distance(k, [0, 0, -6])[0], 2);
  assert.ok(distance(k, [0, 0, 0])[0] < 0);
});

test("the operators of sets join, keep what is shared and take away", () => {
  const found = read(example), bracket = named(found, "bracket").tree;
  const of = id => found.sources[id].name;
  // In the plate, under the foot.
  assert.ok(distance(bracket, [20, 0, 0])[0] < 0);
  // In a hole: outside the solid, and the wall that is nearest belongs to the hole.
  const [inHole, hole] = distance(bracket, [30, 16, 0]);
  near(inHole, 2.6);
  assert.equal(of(hole), "hole");
  // The same hole on the other three corners.
  for (const [x, y] of [[-30, 16], [30, -16], [-30, -16]]) near(distance(bracket, [x, y, 0])[0], 2.6);
  // In the bore, and in the slot above it.
  assert.equal(of(distance(bracket, [0, 0, 17])[1]), "bore");
  assert.ok(distance(bracket, [0, 0, 17])[0] > 0);
  assert.ok(distance(bracket, [0, 0, 29])[0] > 0);
  // In the wall of the sleeve.
  assert.ok(distance(bracket, [12, 0, 17])[0] < 0);
  const shared = read("Ball a {\n  radius = 5\n}\nBall b {\n  radius = 5\n  x = 6\n}\nboth: Solid = a & b\n");
  const both = named(shared, "both");
  assert.ok(distance(both.tree, [3, 0, 0])[0] < 0);
  assert.ok(distance(both.tree, [-2, 0, 0])[0] > 0);
  assert.deepEqual([both.low[0], both.high[0]], [1, 5]);
});

test("a solid made from another: moved, turned, in a row, in a ring, mirrored", () => {
  const found = read(`Ball b {\n  radius = 1\n  x = 10\n}\nRow r {\n  part = b\n  count = 3\n  y = 5\n}\nRing g {\n  part = b\n  count = 4\n  about = z\n}\nMirror m {\n  part = b\n  across = x\n}\nTurn t {\n  part = b\n  z = 90\n}\nMove v {\n  part = b\n  z = 7\n}\n`);
  const tree = name => named(found, name).tree;
  for (const y of [0, 5, 10]) near(distance(tree("r"), [10, y, 0])[0], -1);
  near(distance(tree("r"), [10, 15, 0])[0], 4);
  for (const [x, y] of [[10, 0], [0, 10], [-10, 0], [0, -10]]) near(distance(tree("g"), [x, y, 0])[0], -1, 1e-6);
  near(distance(tree("m"), [-10, 0, 0])[0], -1);
  near(distance(tree("t"), [0, 10, 0])[0], -1, 1e-6);
  near(distance(tree("v"), [10, 0, 7])[0], -1);
  assert.deepEqual(turned([1, 0, 0], [0, 0, 90]).map(n => Math.round(n * 1e9) / 1e9), [0, 1, 0]);
});

test("the box a solid stands in holds every point of it", () => {
  const found = read(example);
  let seed = 7;
  const next = () => { seed = (seed * 1103515245 + 12345) % 2147483648; return seed / 2147483648; };
  for (const solid of found.solids) {
    for (let i = 0; i < 400; i++) {
      const p = [0, 1, 2].map(axis => solid.low[axis] - 6 + next() * (solid.high[axis] - solid.low[axis] + 12));
      const inside = p.every((n, axis) => n >= solid.low[axis] - 1e-9 && n <= solid.high[axis] + 1e-9);
      if (!inside) assert.ok(distance(solid.tree, p)[0] >= -1e-9, `${solid.name} reaches ${p}`);
    }
  }
});

test("the shader keeps its text when only a size changes", () => {
  const a = program(named(read(example), "bracket").tree);
  const b = program(named(read(example.replace("wide = 80", "wide = 96")), "bracket").tree);
  assert.equal(a.source, b.source);
  assert.notDeepEqual(a.values, b.values);
  assert.equal(a.values.length % 4, 0);
  assert.match(a.source, new RegExp(`uniform vec4 u\\[${a.values.length / 4}\\];`));
  // Every size is a place in the list, none a number in the text of the question.
  const map = a.source.slice(a.source.indexOf("vec3 map("), a.source.indexOf("vec3 linear("));
  assert.doesNotMatch(map.replace(/\* 0\.5|\b\d+\.0\b|u\[\d+\]/g, ""), /\d\.\d/);
  // Another way to build the solid is another shader.
  const c = program(named(read(example.replace("\\ slot", "")), "bracket").tree);
  assert.notEqual(a.source, c.source);
  // The words a shader may not use as names (they stopped the first one).
  assert.doesNotMatch(a.source.replace(/\/\/[^\n]*/g, ""), /\b(half|input|output|fixed|flat|out|inout)\b/);
});

test("the view shows the whole solid, and a click finds the shape under it", () => {
  const found = read(example), bracket = named(found, "bracket");
  for (const shape of [1.6, 1, 0.5]) {
    const view = whole(bracket.low, bracket.high, shape), { eye, right, up, fwd } = frame(view);
    const dot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
    for (const [a, b] of [[right, up], [right, fwd], [up, fwd]]) near(dot(a, b), 0);
    for (const axis of [right, up, fwd]) near(dot(axis, axis), 1);
    // Every corner of its box is in the picture.
    for (const x of [bracket.low[0], bracket.high[0]]) for (const y of [bracket.low[1], bracket.high[1]]) for (const z of [bracket.low[2], bracket.high[2]]) {
      const to = [x - eye[0], y - eye[1], z - eye[2]], deep = dot(to, fwd);
      assert.ok(deep > 0);
      assert.ok(Math.abs(dot(to, up) / deep) <= Math.tan(HALF) + 1e-9);
      assert.ok(Math.abs(dot(to, right) / deep) <= Math.tan(HALF) * shape + 1e-9);
    }
  }
  const view = whole(bracket.low, bracket.high);
  const middle = rayAt(view, 0, 0), hit = cast(bracket.tree, middle.eye, middle.ray, view.away * 3);
  assert.ok(hit);
  assert.equal(found.sources[hit.id].name, "sleeve");
  near(distance(bracket.tree, hit.at)[0], 0, 0.05);
  const corner = rayAt(view, 0.98, 0.98);
  assert.equal(cast(bracket.tree, corner.eye, corner.ray, view.away * 3), null);
});

test("the caret in the text of a part lights the faces of that part", () => {
  const found = read(example), bracket = named(found, "bracket");
  const at = text => example.indexOf(text) + 2;
  assert.equal(solidAt(found, at("radius = 2.6")).name, "hole");
  assert.equal(solidAt(found, at("part = holes")).name, "drilled");
  assert.deepEqual(litOf(found, bracket, at("radius = 2.6")).map(id => found.sources[id].name), ["hole"]);
  assert.deepEqual(litOf(found, bracket, at("part = holes")).map(id => found.sources[id].name), ["hole"]);
  assert.deepEqual(litOf(found, bracket, at("radius = 14")).map(id => found.sources[id].name), ["sleeve"]);
  // In the whole solid, or nowhere: nothing is lit.
  assert.deepEqual(litOf(found, bracket, at("bracket: Solid")), []);
  assert.deepEqual(litOf(found, bracket, -1), []);
  // A part the shown solid is not made of lights nothing in it.
  assert.deepEqual(litOf(found, named(found, "plate"), at("radius = 14")), []);
});

test("what cannot be read is a note on the solid, not an error of the text", () => {
  const text = "Box b {\n  wide = 3\n  deep = 2\n}\nCylinder c {\n  radius = 0\n  high = 4\n}\nwhole: Solid = b | nothing\n";
  const found = read(text);
  assert.equal(named(found, "b").tree, null);
  assert.match(named(found, "b").notes.join(" "), /high/);
  assert.match(named(found, "c").notes.join(" "), /radius/);
  assert.match(named(found, "whole").notes.join(" "), /nothing/);
  assert.equal(sized(named(found, "b")), "");
  assert.deepEqual(checkAll(URI, text).findings.filter(finding => finding.severity === "error"), []);
});

test("a text that declares one of the names itself keeps it", () => {
  const found = read("Box = {small, large}\nBox crate = small\n");
  assert.deepEqual(found.solids, []);
});

test("a size may name another value by a bare name, and an axis stays an axis", () => {
  const text = `size = 14
Cylinder sleeve {
    radius = size
    high = 34
    along = y
    y = 5
    z = 17
}
Cylinder bore {
    radius = sleeve.radius
    high = 40
    along = y
    z = 17
}
bracket: Solid = sleeve \\ bore
`;
  const found = read(text), sleeve = named(found, "sleeve"), bracket = named(found, "bracket");
  assert.deepEqual(sleeve.notes, []);
  assert.deepEqual(bracket.notes, []);
  // Laid along y: 34 long in y, 28 across in x.
  near(sleeve.high[1] - sleeve.low[1], 34);
  near(sleeve.high[0] - sleeve.low[0], 28);
});

test("a size that has to be in a set of numbers is moved inside that set", () => {
  const text = "Width = 20..40 by 2\nBox foot {\n    wide: Width = 28\n    deep: 30..40 = 34\n    high: Natural by 2 = 14\n    z = 10\n}\n";
  const found = read(text), foot = named(found, "foot");
  assert.ok(foot.tree);
  const field = name => foot.parameters.find(parameter => parameter.name === name);
  assert.deepEqual(field("wide").bounds, { low: 20, high: 40, step: 2, from: 20, gaps: false });
  const wide = sliderRange(field("wide"));
  assert.deepEqual([wide.min, wide.max, wide.step, wide.value], [20, 40, 2, 28]);
  // Whatever the slider says, the value that is read is one of the set.
  assert.deepEqual([wide.read(29), wide.read(100), wide.read(20)], [30, 40, 20]);
  // Any number between two ends, ten wide: moved in tenths.
  const deep = sliderRange(field("deep"));
  assert.deepEqual([deep.min, deep.max, deep.step], [30, 40, 0.1]);
  // No highest number: the slider reaches as far as for a size without a set, on the grid of the set, and a length stays above zero.
  const high = sliderRange(field("high"));
  assert.deepEqual([high.min, high.max, high.step], [2, 28, 2]);
  assert.equal(sliderRange(field("z")).step, 1);
  // A value outside its set gets no slider: the text has an error to fix first.
  const wrong = read(text.replace("wide: Width = 28", "wide: Width = 29"));
  assert.equal(sliderRange(named(wrong, "foot").parameters.find(parameter => parameter.name === "wide")), undefined);
  assert.ok(checkAll(URI, text.replace("wide: Width = 28", "wide: Width = 29")).findings.some(f => f.code === "invalid-value"));
});
