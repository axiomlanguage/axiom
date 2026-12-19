// Renderers: a `.jsx` file a function on a type draws with (`dial: Angle -> Dial ! {}`), made into what a frame can run
// (web/src/jsx.ts, web/src/embeds.ts, crates/axiom-core/src/embed.rs).
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const root = new URL("../", import.meta.url).pathname;
const { calls, scriptOf, RendererError } = await import(`${root}out/web/jsx.js`);
const { beside, renderDocument, rowHtml, shapeOf } = await import(`${root}out/web/embeds.js`);
const core = await import(`${root}out/web/core.js`);

const bytes = readFileSync(`${root}out/src/axiom_core.wasm`);
globalThis.fetch = async () => new Response(bytes, { headers: { "content-type": "application/wasm" } });
await core.loadCore("axiom_core.wasm");

// What an element becomes, read back: a call is a list of its tag, what is said of it and what it holds.
const h = (tag, said, ...held) => ({ tag, said, held });
const F = "fragment";
const made = (source, names = {}) => new Function("__h", "__F", ...Object.keys(names), `return (${calls(source)});`)(h, F, ...Object.values(names));

test("an element is a call: its tag, what is said of it, what it holds", () => {
  assert.deepEqual(made(`<a href="x" on>to <b>there</b>!</a>`), h("a", { href: "x", on: true }, "to ", h("b", null, "there"), "!"));
  assert.deepEqual(made(`<br />`), h("br", null));
  assert.deepEqual(made(`<></>`), h(F, null));
  // A name in small letters is an element of the page; any other is a component of the file.
  const Dial = () => null, ui = { Dial };
  assert.equal(made(`<Dial />`, { Dial }).tag, Dial);
  assert.equal(made(`<ui.Dial />`, { ui }).tag, Dial);
  assert.equal(made(`<my-dial />`).tag, "my-dial");
});

test("what stands in { } is code, and may hold elements again", () => {
  const got = made(`<ul class={kind} {...rest} data-n={1 + 1}>{items.map(i => <li key={i}>{i > 1 ? <b>{i}</b> : "one"}</li>)}{/* nothing */}</ul>`, { kind: "list", rest: { id: "u" }, items: [1, 2] });
  assert.deepEqual(got.said, { class: "list", id: "u", "data-n": 2 });
  assert.deepEqual(got.held, [[h("li", { key: 1 }, "one"), h("li", { key: 2 }, h("b", null, 2))]]);
  assert.deepEqual(made("<p title={`a ${n < 2 ? `<${n}>` : \"\"} b`} />", { n: 1 }).said, { title: "a <1> b" });
  assert.deepEqual(made(`<p>{ok && <i />}</p>`, { ok: true }).held, [h("i", null)]);
  assert.deepEqual(made(`<p icon=<i /> />`).said, { icon: h("i", null) });
});

test("text between elements is what a person reads: line breaks are no text", () => {
  assert.deepEqual(made(`<p>\n  one\n  two <b>three</b>\n  four\n</p>`).held, ["one two ", h("b", null, "three"), "four"]);
  assert.deepEqual(made(`<p>{a} to {b}</p>`, { a: 1, b: 2 }).held, [1, " to ", 2]);
  assert.deepEqual(made(`<p title="a &amp; b">&lt;&#65;&#x42;&nbsp;&unknown;</p>`), h("p", { title: "a & b" }, "<AB &unknown;"));
});

test("what only looks like an element is left alone", () => {
  const source = `const a = n < m, b = x<y>z, c = "<i>", d = '<i>', e = \`<i>\`, f = /<i>/g.test(s), g = (n) < m; // <i>\n/* <i> */ const k = a / 2 / 3;`;
  assert.equal(calls(source), source);
  assert.equal(calls(`return <i/>`), `return __h("i", null)`);
  assert.equal(calls(`x = y => <i/>`), `x = y => __h("i", null)`);
});

test("what does not read says the line", () => {
  for (const [source, said] of [
    ["const a = 1;\nconst b = <p>\n  <b>x</p>;", /line 3: <\/b> is expected, to close the <b> of line 3/],
    ["<p>", /line 1: <p> is not closed/],
    ["<p a=1 />", /after a= a text in quotes or \{ \} is expected/],
    ["<p {a} />", /can only spread/],
    ["f(<p>{x</p>)", /^line 1: /],
    ["const s = 'abc", /a text is not closed/],
  ]) assert.throws(() => calls(source), error => error instanceof RendererError && said.test(error.message), source);
});

test("a renderer is a module made plain: what it imports the frame holds, what it exports is drawn", () => {
  const script = scriptOf(`import { useState, useRef as ref } from "preact/hooks";\nimport * as P from 'preact'\nimport "preact";\nexport const HIGH = 3;\nexport default function Shown({ value }) { return <b>{value}{HIGH}</b>; }\n`);
  assert.doesNotMatch(script, /\b(import|export)\b/);
  const preact = { marker: 1 }, hooks = { useState: 1, useRef: 2 };
  const Shown = new Function("__h", "__F", "preact", "preactHooks", script)(h, F, preact, hooks);
  assert.deepEqual(Shown({ value: 7 }), h("b", null, 7, 3));

  // Another name for what is exported, and an arrow, are drawn the same way.
  assert.equal(new Function("__h", "__F", scriptOf(`const A = () => <i />;\nexport default A;`))(h, F)().tag, "i");
  assert.throws(() => scriptOf(`import x from "./other.js";\nexport default () => null`), /line 1: a renderer runs alone in its frame and can import only from "preact" and "preact\/hooks", not from ".\/other.js"/);
  assert.throws(() => scriptOf(`import React from "preact";\nexport default () => null`), /gives names, not one thing/);
  assert.throws(() => scriptOf(`const A = () => null;`), /gives no component/);
});

test("the examples are renderers, and draw what the editor gives them", () => {
  const read = name => scriptOf(readFileSync(`${root}examples/render/${name}.jsx`, "utf8"));
  const Stops = new Function("__h", "__F", read("stops"))(h, F);
  let said;
  const drawn = Stops({ value: "medium", choices: ["small", "medium", "large"], change: value => { said = value; } });
  const stops = drawn.held[0].held[0].map(part => part.held[1]);
  assert.deepEqual(stops.map(stop => stop.said["aria-pressed"]), [false, true, false]);
  stops[2].said.onClick();
  assert.equal(said, "large");
  assert.equal(drawn.held[1].held[0], "medium");

  const Dial = new Function("__h", "__F", "preactHooks", read("dial"))(h, F, { useRef: () => ({ current: { getBoundingClientRect: () => ({ left: 0, top: 0, width: 132, height: 132 }) } }) });
  const dial = Dial({ value: 45, name: "turn", bounds: { low: -180, high: 180, step: 5 }, change: value => { said = value; } }).held[0];
  assert.deepEqual([dial.said["aria-valuemin"], dial.said["aria-valuemax"], dial.said["aria-valuenow"]], [-180, 180, 45]);
  // A press to the right of the middle is five sixths of the way round, and the dial says a number of the set.
  dial.said.onPointerDown({ clientX: 120, clientY: 66, pointerId: 1, currentTarget: { setPointerCapture() {} } });
  assert.equal(said, 120);
  dial.said.onKeyDown({ key: "ArrowDown", preventDefault() {} });
  assert.equal(said, 40);
});

test("the core names the file of a renderer, and the page reads it beside the text", () => {
  const text = readFileSync(`${root}examples/render/shown.axiom`, "utf8");
  const uri = "file:///examples/render/shown.axiom";
  const alone = core.checkAll(uri, text);
  // Each type is drawn by the component its function names; a set nothing draws by its shape.
  assert.deepEqual(core.valuesOf(uri, text).map(embed => [embed.name, embed.through, embed.renderer]), [["turn", "Dial", "./dial.jsx"], ["volume", "Dial", "./dial.jsx"], ["size", "Stops", "./stops.jsx"], ["level", null, null]]);
  assert.deepEqual(alone.findings.map(finding => finding.code), ["missing-import", "missing-import"]);
  assert.equal(alone.findings.every(finding => finding.severity === "information"), true);
  // With the files the page holds, nothing is missing; nothing of a renderer is read as Axiom.
  const held = ["dial", "stops"].map(name => ({ uri: `file:///examples/render/${name}.jsx`, text: readFileSync(`${root}examples/render/${name}.jsx`, "utf8") }));
  assert.deepEqual(core.checkAll(uri, text, held).findings, []);
  assert.deepEqual(core.checkAll(uri, text, held.slice(0, 1)).findings.map(finding => finding.message), ["Import file is unavailable in this workspace: ./stops.jsx"]);

  assert.equal(beside("examples/render/shown.axiom", "./dial.jsx"), "examples/render/dial.jsx");
  assert.equal(beside("examples/render/shown.axiom", "../ui/dial.jsx"), "examples/ui/dial.jsx");
  assert.equal(beside("shown.axiom", "./ui/dial.jsx"), "ui/dial.jsx");
  assert.equal(beside("a/shown.axiom", "../../dial.jsx"), null);
  assert.equal(beside("shown.axiom", ".//dial.jsx"), null);
});

test("a renderer is drawn in a frame: a slot in the row, and a document that holds Preact and the component", () => {
  const text = readFileSync(`${root}examples/render/shown.axiom`, "utf8");
  const [turn] = core.valuesOf("file:///shown.axiom", text);
  assert.deepEqual(shapeOf(turn), { kind: "render", file: "./dial.jsx" });
  assert.match(rowHtml(turn, "turn", false, 140), /^<span class="embed-slot" data-frame="turn" data-height="140"><\/span>$/);
  // Until the file is here the page shows the value as if no renderer was named: the control of its set.
  assert.match(rowHtml({ ...turn, renderer: null, through: null, notes: ["./dial.jsx: there is no such file"] }, "turn", false), /type="range".*embed-note">\.\/dial\.jsx: there is no such file/);

  const held = readFileSync(`${root}out/web/preact.js`, "utf8");
  assert.match(held, /^\/\*\nPreact \d+\.\d+\.\d+, https:\/\/preactjs\.com\n\nThe MIT License/);
  const preact = new Function(`${held}; return { preact, preactHooks };`)();
  assert.equal(typeof preact.preact.render, "function");
  assert.equal(typeof preact.preactHooks.useState, "function");

  const script = scriptOf(`export default () => <b>{"</script><!-- x"}</b>`);
  const page = renderDocument(turn, script, held, [["--fg", "#fff"], ["--bad", "red;}body{display:none"]]);
  // Every script of the document reads, and none is ended by what the component says.
  const scripts = [...page.matchAll(/<script>([\s\S]*?)<\/script>/g)].map(found => found[1]);
  assert.equal(scripts.length, 4);
  for (const one of scripts) new Function(one);
  assert.match(scripts[0], /"name":"turn","type":"Angle","value":"45".*"bounds":\{"from":-180,"gaps":false,"high":180,"low":-180,"step":5\}/);
  assert.match(scripts[3], /<\\\/script><\\!-- x/);
  assert.match(page, /<div id="shown"><\/div>/);
  assert.doesNotMatch(page, /display:none/);
});
