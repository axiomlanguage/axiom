// Embeds: what the page makes of the value of a name, drawn as its type says
// (web/src/embeds.ts, crates/axiom-core/src/embed.rs, docs/sketch/56-hover.axiom).
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const root = new URL("../", import.meta.url).pathname;
const embedsModule = await import(`${root}out/web/embeds.js`);
const { colourOf, frameDocument, linkOf, rowHtml, shapeOf, stepped, tones, written } = embedsModule;
const core = await import(`${root}out/web/core.js`);

// core.ts loads the core with fetch; here it gets the file.
const bytes = readFileSync(`${root}out/src/axiom_core.wasm`);
globalThis.fetch = async () => new Response(bytes, { headers: { "content-type": "application/wasm" } });
await core.loadCore("axiom_core.wasm");

// Every value of a text, as the hover shows each.
const embedsOf = text => core.valuesOf("file:///embeds.axiom", text);
const example = readFileSync(`${root}examples/embeds.axiom`, "utf8");

test("every value of the example is drawn as its type says, and nothing asks for it", () => {
  const found = embedsOf(example);
  assert.deepEqual(found.map(e => e.name), ["accent", "issue", "tone", "columns", "shape", "turn", "ready", "home", "shipped", "total", "result", "boiler"]);
  assert.deepEqual(found.map(e => shapeOf(e).kind), ["colour", "link", "choice", "number", "frame", "frame", "frame", "link", "frame", "number", "choice", "frame"]);
  assert.equal(found[9].value, "7");
  assert.equal(found[10].value, "pass");
  // A function on Reading gives a structure, written out through Cards.
  assert.equal(found[11].through, "gauge");
  assert.equal(found[11].shown, '<b class="badge loud">high: 7</b>');
  assert.equal(found[11].value_at, null);
  // Its structure names `r.level` as it is: that field is offered, at its place.
  assert.deepEqual(found[11].fields.map(f => f.name), ["level"]);
  const level = found[11].fields[0].value_at;
  assert.equal(example.slice(level.start, level.end), "7");
  // The drawing keeps a slot for the frame, then a control for `level` under it.
  const boiler = rowHtml(found[11], "boiler", false);
  assert.match(boiler, /data-frame="boiler".*data-embed="boiler\/level".*data-number/);
  assert.ok(!rowHtml(found[11], "boiler", true).includes("<input"));
  const accent = found[0];
  assert.equal(example.slice(accent.value_at.start, accent.value_at.end), "\"#86d9ea\"");
  assert.equal(example.slice(accent.at.start, accent.at.end), "accent");
  // Cards has a text for a solid, an angle and a badge: it draws them, named nowhere.
  assert.deepEqual([found[4], found[5], found[6], found[8]].map(e => e.through), ["Cards", "Cards", "Cards", "Cards"]);
  // It has none for a link: a link is drawn by its shape, and nothing is missing.
  assert.equal(found[7].through, null);
  assert.deepEqual(found[7].notes, []);
  // The example asks for nothing: no line of it says `show`.
  assert.ok(!/^\s*show\b/m.test(example));
});

test("a colour, an address and a number are known by their shape", () => {
  assert.equal(colourOf("#86d9ea"), "#86d9ea");
  assert.equal(colourOf(" oklch(70% 0.1 200) "), "oklch(70% 0.1 200)");
  for (const not of ["red", "#12", "#86d9eg", "url(x)", "rgb(0 0 0); x"]) assert.equal(colourOf(not), null, not);
  const seven = tones("#86d9ea");
  assert.equal(seven.length, 7);
  assert.equal(seven[3], "#86d9ea");
  assert.deepEqual([tones("#fff")[3], tones("#000")[0], tones("#000")[6]], ["#ffffff", "#000000", "#999999"]);
  assert.deepEqual(tones("rgb(0 0 0)"), []);

  assert.deepEqual(linkOf("https://github.com/octocat/Hello-World/issues/29"), { href: "https://github.com/octocat/Hello-World/issues/29", kind: "issue", title: "octocat/Hello-World#29", detail: "github.com" });
  assert.equal(linkOf("https://github.com/octocat/Hello-World/pull/7").kind, "pull request");
  assert.deepEqual(linkOf("https://www.axlang.dev/docs/?a=1#b"), { href: "https://www.axlang.dev/docs/?a=1#b", kind: "link", title: "axlang.dev", detail: "/docs/?a=1#b" });
  for (const not of ["javascript:alert(1)", "ftp://example.org", "example.org", "https://a b", "see https://example.org"]) assert.equal(linkOf(not), null, not);

  assert.deepEqual([stepped("3", 1), stepped("3", -4), stepped("0.50", 1), stepped("-1.5", -1), stepped("x", 1)], ["4", "-1", "0.51", "-1.6", null]);
});

test("a Color of the library is a swatch, by its digits or by its name", () => {
  const text = 'import { Color } from "axiom:values"\nTone = {plain, loud}\nsky: Color = "#86d9ea"\nleaf: Color = teal\nword: Tone = loud\n';
  const [sky, leaf, word] = embedsOf(text);
  assert.deepEqual(core.checkAll("file:///embeds.axiom", text).findings.filter(f => f.severity === "error"), []);
  assert.deepEqual(shapeOf(sky), { kind: "colour", colour: "#86d9ea", tones: tones("#86d9ea") });
  // A name is a colour only when its type holds colours; the page paints it if the browser knows it.
  assert.deepEqual(shapeOf(leaf), { kind: "colour", colour: "teal", tones: [] });
  assert.match(rowHtml(leaf, "leaf", false), /data-colour="teal"/);
  assert.equal(shapeOf(word).kind, "choice");
  // A type a file writes itself, `Colour`, is taken the same way.
  const [own] = embedsOf("Colour\nc: Colour = red\n");
  assert.deepEqual(shapeOf(own), { kind: "colour", colour: "red", tones: [] });
});

test("an embed writes nothing but a value of its own kind", () => {
  const [tone, size, colour, count, open] = embedsOf("Tone = {plain, loud}\nColour\ntone: Tone = loud\nsize: {\"s\", \"m\"} = \"m\"\nc: Colour = \"#000\"\nn: Number = 3\nopen: Colour\n");
  assert.deepEqual([written(tone, "plain"), written(tone, "other"), written(tone, "plain }\nx")], ["plain", null, null]);
  assert.deepEqual([written(size, "s"), written(size, "l")], ["\"s\"", null]);
  // A text is written in quotes, whatever it holds: it cannot end the text it stands in.
  assert.equal(written(colour, "\" }\nrule \"x"), "\"\\\" }\\nrule \\\"x\"");
  assert.deepEqual([written(count, 4), written(count, "4.5"), written(count, "4; x"), written(count, "name")], ["4", "4.5", null, null]);
  assert.deepEqual([written(colour, {}), written(colour, null), written(colour, "x".repeat(5000))], [null, null, null]);
  // Without a value in the text there is no place to write to.
  assert.equal(written(open, "#fff"), null);
  assert.equal(shapeOf(open).kind, "plain");
});

test("a row offers its controls only while the text can be written", () => {
  const [tone, colour] = embedsOf("Tone = {plain, loud}\nColour\ntone: Tone = loud\nc: Colour = \"#86d9ea\"\n");
  const free = rowHtml(tone, "tone", false), locked = rowHtml(tone, "tone", true);
  assert.match(free, /<button type="button" class="embed-choice" data-set="plain" aria-pressed="false">plain<\/button>/);
  assert.match(free, /data-set="loud" aria-pressed="true"/);
  assert.ok(!locked.includes("<button") && !locked.includes("data-set"));
  const swatch = rowHtml(colour, "c", false);
  assert.match(swatch, /class="embed-swatch" data-colour="#86d9ea"/);
  assert.equal(swatch.match(/class="embed-tone/g).length, 7);
  // The page's policy allows no style in a text: a colour is named, not written as a style.
  assert.ok(!/style=/.test(swatch));
  const hostile = embedsOf("Colour\nc: Colour = \"<img src=x onerror=alert(1)>\"\n")[0];
  assert.ok(!rowHtml(hostile, "\"><b>", false).includes("<img"));
});

test("what a destination writes is a document of its own, or a text", () => {
  const [card] = embedsOf("Angle\nDestination\nDestination Cards {\n    Angle = '<b>$value</b>'\n}\nturn: Angle = 40\n");
  const [plain] = embedsOf("Angle\nDestination\nDestination Notes {\n    Angle = 'turned by $value'\n}\nturn2: Angle = 50\n");
  assert.deepEqual(shapeOf(card), { kind: "frame", html: "<b>40</b>" });
  assert.deepEqual(shapeOf(plain), { kind: "text", text: "turned by 50" });
  assert.match(rowHtml(card, "turn", false, 96), /class="embed-slot" data-frame="turn" data-height="96"/);
  // Two destinations with a text for one type draw nothing, and say which.
  const [twice] = embedsOf("Angle\nDestination\nDestination Cards {\n    Angle = '<b>$value</b>'\n}\nDestination Notes {\n    Angle = 'x'\n}\nturn: Angle = 40\n");
  assert.equal(twice.through, null);
  assert.deepEqual(twice.notes, ["Cards and Notes each draw Angle; none is used."]);
  const page = frameDocument({ ...card, name: "</script><script>alert(1)" }, "<b>40</b>", [["--fg", "#f2f2f2"], ["--x", "red;} body{display:none"], ["color-scheme", "dark"], ["--empty", " "]]);
  assert.ok(page.endsWith("<b>40</b>"));
  assert.match(page, /:root\{--fg:#f2f2f2;color-scheme:dark\}/);
  // A name cannot end the script it is told in.
  assert.equal(page.match(/<script>/g).length, 1);
  assert.match(page, /"value":"40"/);
  assert.match(page, /parent\.postMessage\(\{ axiom: "set", value \}, "\*"\)/);
});

// A number of a set of numbers (crates/axiom-core/src/analysis.rs, Bounds): the set says what its control is.
const numbers = "Even = Natural by 2\nWidth = 10..120 by 2\nShare = 0..1\nAngle = -180..180 by 0.5\nEdge = Width \\ {12}\n";
const shownNumber = line => embedsOf(`${numbers}${line}\n`)[0];

test("the core says where the numbers of a set lie, and a list stays a list", () => {
  assert.deepEqual(shownNumber("w: Width = 80").bounds, { low: 10, high: 120, step: 2, from: 10, gaps: false });
  assert.deepEqual(shownNumber("n: Even = 4").bounds, { low: 0, high: null, step: 2, from: 0, gaps: false });
  assert.deepEqual(shownNumber("s: Share = 0.25").bounds, { low: 0, high: 1, step: null, from: 0, gaps: false });
  assert.deepEqual(shownNumber("w: 0..100 by 5 = 35").bounds, { low: 0, high: 100, step: 5, from: 0, gaps: false });
  assert.equal(shownNumber("e: Edge = 14").bounds.gaps, true);
  assert.equal(shownNumber("t: Text = \"x\"").bounds, null);
  const listed = shownNumber("p: {10, 14, 18} = 14");
  assert.equal(listed.bounds, null);
  assert.equal(shapeOf(listed).kind, "choice");
  // A value outside its set is an error of the text, whatever control shows it.
  assert.ok(core.checkAll("file:///n.axiom", `${numbers}w: Width = 81\n`).findings.some(f => f.code === "invalid-value"));
});

test("a set with two ends is a slider, any other a field with a step on either side", () => {
  const { controlOf, within, nearest, allowed, moved } = embedsModule;
  const width = shownNumber("w: Width = 80").bounds, even = shownNumber("n: Even = 4").bounds;
  const share = shownNumber("s: Share = 0.25").bounds, angle = shownNumber("a: Angle = -90.5").bounds;
  assert.deepEqual(controlOf(width, "80"), { kind: "slider", min: 10, max: 120, step: 2, places: 0 });
  assert.deepEqual(controlOf(even, "4"), { kind: "field", min: 0, max: null, step: 2, places: 0 });
  // Any number between two ends, one wide: moved in hundredths, or nothing could be chosen.
  assert.deepEqual(controlOf(share, "0.25"), { kind: "slider", min: 0, max: 1, step: 0.01, places: 2 });
  assert.deepEqual(controlOf(angle, "-90.5"), { kind: "slider", min: -180, max: 180, step: 0.5, places: 1 });
  // No set: a step of the last place written, as before.
  assert.deepEqual(controlOf(null, "0.50"), { kind: "field", min: null, max: null, step: 0.01, places: 2 });

  assert.deepEqual([80, 81, 8, 122, 10, 120].map(n => within(width, n)), [true, false, false, false, true, true]);
  assert.deepEqual([0.3, 1, 1.01, -0.1].map(n => within(share, n)), [true, true, false, false]);
  assert.deepEqual([-90.5, 0.25, 180].map(n => within(angle, n)), [true, false, true]);
  assert.deepEqual([81, 9, 500, 79.2].map(n => nearest(width, n)), [82, 10, 120, 80]);
  assert.deepEqual([-3, 7].map(n => nearest(even, n)), [0, 8]);

  assert.equal(allowed(width), "10 to 120, in steps of 2");
  assert.equal(allowed(even), "0 or more, in steps of 2");
  assert.equal(allowed(share), "0 to 1");
  assert.equal(allowed({ low: 0, high: null, step: 1, from: 0, gaps: false }), "0 or more, whole");
  assert.equal(allowed({ low: null, high: null, step: 1, from: 0, gaps: false }), "whole numbers");
  assert.equal(allowed({ low: null, high: null, step: null, from: 0, gaps: false }), "any number");
  assert.match(allowed(shownNumber("e: Edge = 14").bounds), /not all of them$/);

  // A step moves inside the set and stops where it ends.
  assert.deepEqual([moved(width, "80", 1), moved(width, "80", -1), moved(width, "120", 1), moved(width, "10", -1)], ["82", "78", null, null]);
  assert.deepEqual([moved(even, "0", -1), moved(even, "0", 1)], [null, "2"]);
  assert.deepEqual([moved(angle, "0", 1), moved(angle, "-0.5", 1), moved(share, "0.25", 1)], ["0.5", "0", "0.26"]);
  assert.deepEqual([moved(null, "3", 1), moved(null, "0.50", -1), moved(null, "x", 1)], ["4", "0.49", null]);
});

test("the row of a number holds its control, and only a number of the set is written", () => {
  const width = shownNumber("w: Width = 80"), even = shownNumber("n: Even = 4"), free = shownNumber("k: Number = 3");
  const slider = rowHtml(width, "w", false);
  assert.match(slider, /<input class="embed-number embed-slider" type="range" data-number min="10" max="120" step="2" value="80"/);
  assert.match(slider, /<input class="embed-number embed-field" type="number" data-number min="10" max="120" step="2" value="80"/);
  assert.match(slider, /10 to 120, in steps of 2/);
  const field = rowHtml(even, "n", false);
  assert.doesNotMatch(field, /type="range"/);
  assert.match(field, /data-set="2".*type="number" data-number min="0" step="2" value="4".*data-set="6"/);
  // Without a set the steps are those of the last place, and nothing is said about a set.
  assert.match(rowHtml(free, "k", false), /data-set="2".*type="number" data-number step="1" value="3".*data-set="4"/);
  // Nothing can be moved in a row that is locked.
  assert.doesNotMatch(rowHtml(even, "n", true), /<input|<button/);
  assert.match(rowHtml(width, "w", true), /type="range"[^>]* disabled/);

  assert.deepEqual([written(width, "82"), written(width, 82), written(width, "81"), written(width, "8"), written(width, "82.0"), written(width, "x")], ["82", "82", null, null, "82", null]);
  assert.deepEqual([written(even, "6"), written(even, "7"), written(even, "-2")], ["6", null, null]);
  assert.deepEqual([written(free, "3.75"), written(free, "x")], ["3.75", null]);
  const share = shownNumber("s: Share = 0.25");
  assert.deepEqual([written(share, "0.5"), written(share, "1.5"), written(share, "0.333")], ["0.5", null, "0.333"]);
});

test("a number below zero is one value, shown and written with its sign", () => {
  const text = `${numbers}Cold = ..0\nturn: Angle = -22.5\nbelow: Cold = -3\n`;
  const [turn, below] = embedsOf(text);
  assert.equal(turn.value, "-22.5");
  assert.equal(text.slice(turn.value_at.start, turn.value_at.end), "-22.5");
  assert.match(rowHtml(turn, "turn", false), /type="range" data-number min="-180" max="180" step="0.5" value="-22.5"/);
  assert.deepEqual([written(turn, "-23"), written(turn, "-22.75"), written(turn, "180.5")], ["-23", null, null]);
  // No lowest number: a field, and its steps end at zero.
  const row = rowHtml(below, "below", false);
  assert.doesNotMatch(row, /type="range"/);
  assert.match(row, /data-set="-4".*max="0".*value="-3".*data-set="-2"/);
  assert.deepEqual([written(below, "0"), written(below, "1")], ["0", null]);
});

test("a value of a namespace is written only at its own literal", () => {
  const text = 'namespace Palette {\n    accent: Text = "#86d9ea"\n}\n';
  const [target] = embedsOf(text);
  assert.equal(target.path, "Palette.accent");
  assert.equal(text.slice(target.value_at.start, target.value_at.end), '"#86d9ea"');
  assert.equal(written(target, "#ffffff"), '"#ffffff"');
});

test("the served editor can load a renderer through a nested Axiom import", async () => {
  const { dependencies, sourceUri } = await import(root + "out/web/source-dependencies.js");
  const entry = "app.axiom";
  const rootText = "import { { Cards from \"cards.axiom\" } from \"previews/\" } from \"./ui/\"\nColour\naccent: Colour = \"#86d9ea\"\n";
  const files = {"ui/previews/cards.axiom":"import Accent from \"../../app.axiom\"\nVisualiser\nVisualiser Cards { Colour = \"<b>$value</b>\" }\n"};
  const seen = [];
  const loaded = await dependencies(entry, rootText, core.sourceImports, async path => { seen.push(path); return files[path]; });
  assert.deepEqual(seen, ["ui/previews/cards.axiom"]);
  const [preview] = core.valuesOf(sourceUri(entry), rootText, loaded.sources);
  assert.equal(preview.shown, "<b>#86d9ea</b>");
  assert.equal(shapeOf(preview).kind, "frame");
});

test("a solid already in the main viewer gets its controls without a second canvas", async () => {
  const { ModelEmbeds } = await import(`${root}out/web/model-embeds.js`);
  const source = "Box foot {\n    wide = 28\n    deep = 34\n    high = 14\n}\n";
  const found = core.solidsOf("file:///solid.axiom", source), part = found.solids[0];
  assert.ok(part.tree);
  const fake = tag => ({
    tag, dataset: {}, children: [], addEventListener() {}, setAttribute() {}, toggleAttribute() {},
    append(...nodes) { for(const node of nodes){ this.children.push(node); node.parentElement=this; } },
    replaceChildren(...nodes) { this.children=[]; this.append(...nodes); },
  });
  const slot=fake("div");
  slot.closest=()=>({ dataset: { embed: "foot" } });
  const before = globalThis.document, cancel = globalThis.cancelAnimationFrame;
  globalThis.document = { createElement(tag) { assert.notEqual(tag, "canvas"); return fake(tag); } };
  globalThis.cancelAnimationFrame=()=>{};
  try {
    const embeds = new ModelEmbeds(()=>{},()=>{},()=>found);
    embeds.show({ querySelectorAll: ()=>[slot] }, source, found, new Map([["foot",part]]), -1, false, "foot");
    const [model, controls] = slot.children[0].children;
    assert.equal(model.hidden, true);
    assert.ok(controls.children.some(control => control.dataset.field === "high"));
  } finally {
    globalThis.document=before;
    globalThis.cancelAnimationFrame=cancel;
  }
});

test("a PDE-looking call is previewed as source, not a value", () => {
  const [result] = embedsOf("Check\nresult5a: Check = verifySolution((u5,heat))\n");
  assert.equal(result.value, null);
  assert.equal(result.value_at, null);
  assert.match(result.expression, /verifySolution/);
  const row = rowHtml(result, "result5a", false);
  assert.match(row, /embed-expression.*verifySolution.*Not evaluated/);
  assert.doesNotMatch(row, /data-set|<input|no one value/);
  assert.match(rowHtml({...result, expression: "<img src=x>"}, "result5a", false), /&lt;img src=x&gt;/);
});

test("a value in tagged LaTeX preserves the formula and renders MathML through the checker bridge", () => {
  const formula = String.raw`\frac{\partial u}{\partial t} = \frac{\partial^2 u}{\partial x^2}`;
  const [result] = embedsOf("heat = latex" + String.fromCharCode(34) + formula + String.fromCharCode(34) + "\n");
  assert.equal(result.math, formula);
  assert.equal(result.value_at, null);
  assert.match(rowHtml(result, "heat", false), /<math.*<mfrac>/);
  const [invalid] = embedsOf(String.raw`oh = latex"\unknownAxiomCommand{x}"` + "");
  assert.match(rowHtml(invalid, "oh", false), /embed-note/);
});

test("an instance is shown by its fields, and only a field the instance writes can be changed", () => {
  const text = "Tone = {plain, loud}\nAngle = 0..360\nCard {\n    tone: Tone = plain\n    turn: Angle = 10\n}\nCard hello {\n    tone = loud\n}\n";
  const [card] = embedsOf(text);
  assert.equal(shapeOf(card).kind, "fields");
  assert.deepEqual(card.fields.map(field => [field.name, field.value]), [["tone", "loud"], ["turn", "10"]]);
  const html = rowHtml(card, "hello", false);
  // Each field is named and keyed below the instance; its own value is offered as a choice.
  assert.match(html, /data-embed="hello\/tone"><span class="embed-name">tone<\/span>.*data-set="plain"/);
  // The default of the type is shown, says where it comes from and offers nothing to write.
  const [, turn] = html.split('data-embed="hello/turn"');
  assert.match(turn, /disabled.*From Card\./);
  assert.doesNotMatch(turn, /data-set/);
  assert.equal(written(card.fields[0], "plain"), "plain");
  assert.equal(written(card.fields[1], "20"), null);
  // With the row locked, no field offers anything either.
  assert.doesNotMatch(rowHtml(card, "hello", true), /<button/);
});

test("arithmetic is worked out and shown, and nothing is written from it", () => {
  const [, sum, zero] = embedsOf("Angle = 0..360\na = 40\nturn: Angle = a * 2 + 2\nc = 1 / 0\n");
  assert.equal(sum.value, "82");
  assert.equal(sum.worked_out, true);
  assert.equal(sum.value_at, null);
  assert.equal(written(sum, "90"), null);
  const row = rowHtml(sum, "turn", true);
  assert.match(row, /82.*embed-expression">a \* 2 \+ 2<\/code><span class="embed-kind">Worked out/);
  assert.doesNotMatch(row, /data-set/);
  assert.doesNotMatch(row, /embed-step|<input/);
  assert.match(rowHtml(zero, "c", true), /Not evaluated.*Division by zero\./);
});

test("resting on a name shows its value, drawn by the function on its type", () => {
  const text = [
    "Angle = 0..360", "Gauge", "Destination", "Destination Cards {", "    Gauge = '<b>$children</b>'", "}",
    "dial: Angle -> Gauge ! {} = {", "    a in Angle => {", "        return Gauge {", "            a", "        }", "    }", "}",
    "turn: Angle = 45", "again = turn", "",
  ].join("\n");
  assert.deepEqual(embedsOf(text).map(e => e.name), ["turn", "again"]);
  for (const at of [text.indexOf("turn:"), text.lastIndexOf("turn")]) {
    const shown = core.valueAt("file:///hover.axiom", text, at + 1);
    assert.equal(shown.name, "turn");
    assert.equal(shown.through, "dial");
    assert.equal(shown.shown, "<b>45</b>");
  }
  assert.equal(core.valueAt("file:///hover.axiom", text, text.indexOf("Gauge {") + 1), null, "a type shows nothing");
});

test("a call of a function without effects is worked out, and one with effects is not run", () => {
  const text = "Verdict = {pass, fail}\nclassify: {a, b} -> Verdict ! {} = {\n    a => pass\n    b => fail\n}\nsave: Verdict -> Verdict ! {Storage} = {\n    v in Verdict => v\n}\nr: Verdict = classify(b)\ns: Verdict = save(pass)\n";
  const [r, s] = embedsOf(text);
  assert.equal(r.value, "fail");
  assert.equal(r.worked_out, true);
  const row = rowHtml(r, "r", true);
  assert.match(row, /aria-pressed="true"[^>]*>fail.*classify\(b\).*Worked out/);
  assert.doesNotMatch(row, /<button/);
  assert.equal(s.value, null);
  assert.deepEqual(s.notes, ["save has effects ({ Storage }) and is not run."]);
});

// A Flow test asks the same bounded evaluator as the hover, with one literal.
const { calculated } = await import(`${root}out/web/flow-value.js`);
const calculation = (text, input, beside = []) => {
  const uri = "file:///flow.axiom";
  const [flow] = core.workflowsOf(uri, text).flows;
  assert.ok(flow, text);
  return calculated(uri, text, flow, input, beside);
};

test("a pure numeric flow test reads a scalar without adding a value to the file", () => {
  const fn = "double: Number -> Number ! {} = { x in Number => x * 2 }";
  assert.equal(calculation(fn, "4"), "8");
  assert.equal(calculation(fn, "0"), "0");
  assert.equal(calculation(`project Calculator {\n    ${fn}\n}`, " -3.50 "), "-7");
  assert.equal(calculation(fn.replace("x * 2", "x / 2"), "+01"), "0.5");
  assert.deepEqual(embedsOf(fn), []);
});

test("a flow test and a drawing can count through a numeric range", () => {
  const fn = `sum: Integer -> Integer ! {} = {
    n in Integer => {
        var total = 0
        for i in 1..n by 2 { total = total + i }
        return total
    }
}`;
  assert.equal(calculation(fn, "5"), "9");
  assert.equal(calculation(fn, "0"), "0");
  assert.equal(calculation(fn.replace("by 2", "by 0"), "5"), null);
  const text = `Count = 1..10
Row
Destination
Destination Cards {
    Row = '<b>$children</b>'
}
draw: Count -> Row ! {} = {
    n in Count => {
        return Row {
            for i in 1..n by 2 {
                if i < 3 { i }
                else if i > 3 { i }
                else { 0 }
            }
        }
    }
}
counted: Count = 5
`;
  const result = core.valueAt("file:///count.ax", text, text.indexOf("counted") + 1);
  assert.equal(result.through, "draw");
  assert.equal(result.shown.replace(/\s/g, ""), "<b>105</b>");
});

test("flow test input is a decimal in the declared set, never a second expression", () => {
  const fn = "double: Number -> Number ! {} = { x in Number => x * 2 }";
  for (const input of ["", "NaN", "Infinity", "1e2", "0x10", "1 + 2", "double(2)", "2) + double(1", "1)\nx = double(3", "1.00000000000000001"]) {
    assert.equal(calculation(fn, input), null, input);
  }
  assert.equal(calculation(fn.replaceAll("Number", "Natural"), "-1"), null);
  assert.equal(calculation(fn.replaceAll("Number", "Integer"), "1.5"), null);
  assert.equal(calculation(fn.replace("-> Number", "-> Natural"), "-1"), null);
});

test("a test cannot calculate drafts, effects, unsupported results or stopped calls", () => {
  const fn = "double: Number -> Number ! {} = { x in Number => x * 2 }";
  for (const body of [
    "@draft\n" + fn, fn.replace("! {}", ""), fn.replace("! {}", "! {Bank}"),
    fn.replace("x * 2", "x / 0"), fn.replace("x * 2", '"2"'),
    fn.replace("x * 2", "double(x)"), fn.replace("x * 2", "missing(x)"),
    fn.replace("x * 2", "charge(x)") + "\ncharge: Number -> Number ! {Bank} = { x in Number => x }",
  ]) assert.equal(calculation(body, "2"), null, body);
  assert.equal(calculation(fn, "2", [{ uri: "file:///draft.axiom", text: "@draft\n" + fn }]), null);
});

test("a rounded hover cannot produce a false passing test", () => {
  const fn = "f: Number -> Number ! {} = { x in Number => x + 0.0000000000001 }";
  assert.equal(calculation(fn, "1"), null);
  assert.equal(calculation(fn.replace("x + 0.0000000000001", "x / 3"), "1"), null);
});

test("the editor selects the same product row and reads nested arguments in caller order", () => {
  const fares = readFileSync(root + "compiler/browser/fares.ax", "utf8");
  const math = readFileSync(root + "compiler/order-sample.ax", "utf8");
  const value = (source, call) => {
    const text = source + "\nresult = " + call + "\n";
    return core.valueAt("file:///products.ax", text, text.lastIndexOf("result =") + 1);
  };
  assert.equal(value(fares, "main(0)").value, "12");
  assert.equal(value(fares.replace("fare(group, outer)", "fare(day, local)"), "main(0)").value, "14");
  assert.equal(value(fares.replace("(day, outer) => 21", ""), "main(0)").value, null);
  const sameLine = fares.replaceAll(/(\d)\n    \(/g, "$1; (");
  assert.equal(value(sameLine, "main(0)").value, "12");
  assert.equal(value(sameLine.replace("=> 12", "=> { let n = 7; return n + 5 }"), "main(0)").value, "12");
  assert.equal(value(sameLine.replace("; (day, outer) => 21", ""), "main(0)").value, null);
  assert.equal(value(sameLine.replace("(day, outer)", "(day, local)"), "main(0)").value, null);
  assert.equal(value(math, "rounds(1, 5, 2)").value, "3");
  assert.equal(value(math, "residue(frozen(5), rounds(1, 7, 2))").value, "1");
  assert.equal(value(math, "frozen(5,)").value, null);
  assert.deepEqual(value(math, "residue(1/0, 2, 3)").notes, ["residue takes 2 arguments and is given 3."]);
});
