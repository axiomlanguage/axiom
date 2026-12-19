import test from "node:test";
import assert from "node:assert/strict";
import { renderMath } from "../out/web/math.js";
import { shapeOf, rowHtml } from "../out/web/embeds.js";

const embed = (math, other = {}) => ({
  name: "formula", path: "formula", type: "", value: null, value_at: null,
  quoted: false, choices: [], through: null, shown: null, notes: [], math, ...other,
});

test("the built-in LaTeX preview typesets fractions, derivatives and superscripts as MathML", () => {
  const tex = String.raw`\frac{\partial u}{\partial t}=e^{-t}\sin(x)`;
  assert.deepEqual(shapeOf(embed(tex)), { kind: "math", source: tex });
  const markup = rowHtml(embed(tex), "formula", false);
  assert.match(markup, /<math[^>]*display="block"/);
  assert.match(markup, /<mfrac>/);
  assert.match(markup, /<msup>/);
  assert.doesNotMatch(markup, /data-set|embed-note/);
});

test("an explicit destination still controls the preview", () => {
  assert.deepEqual(shapeOf(embed("x", { through: "Sheet", shown: "custom" })), { kind: "text", text: "custom" });
});

test("LaTeX accepts neither resource loads nor HTML and reports invalid syntax as text", () => {
  const preview = tex => rowHtml(embed(tex), "formula", true);
  const active = preview(String.raw`\includegraphics{https://example.test/pic.png}`);
  assert.doesNotMatch(active, /<(img|script)|\b(?:href|src)\s*=/);
  const bad = preview(String.raw`\BAD{<img src=x>}`);
  assert.match(bad, /class="embed-note">LaTeX:/);
  assert.doesNotMatch(bad, /<(img|script)/);
  assert.match(renderMath("").error, /formula/i);
  assert.match(renderMath("x".repeat(4097)).error, /too long/);
});

test("LaTeX macros don't escape the formula they were defined in", () => {
  assert.ok(renderMath(String.raw`\gdef\axiomfoo{1}\axiomfoo`).markup);
  assert.match(renderMath(String.raw`\axiomfoo`).error, /Undefined/);
  assert.match(renderMath(String.raw`\def\x{\x}\x`).error, /expansion/i);
});

import { formulaParts, formulaMarkup } from "../out/web/math.js";
import { formulaAction, cornerHandle } from "../out/web/notation-map.js";

test("formula spans cover UTF-16 source exactly, including spaces and operators in strings", () => {
  const split = s => formulaParts(s).map(p => s.slice(p.start, p.end));
  assert.deepEqual(split("    (a, b) => (a + b) / 2"), ["    ", "(a, b) =>", " ", "(a + b) / 2"]);
  for (const s of ["x = \"🟣 => <tag>\"", "  ", "a = $x^2$ // =>", "a >= b", "\tx =  \t"]) assert.equal(split(s).join(""), s);
  assert.deepEqual(split("x = \"a = b\""), ["x =", " ", '"a = b"']);
  assert.match(formulaMarkup("f: (Natural, Natural) -> Rational"), /ℕ.*×.*ℕ.*→.*ℚ/);
  assert.doesNotMatch(formulaMarkup("(a, b) =>"), /×/);
  assert.match(formulaMarkup("(a + b) / 2"), /<mfrac>/);
  assert.match(formulaMarkup('"#007AFF"'), /data-hex="#007AFF"/);
  assert.doesNotMatch(formulaMarkup('"<img src=x onerror=x>"'), /<img/i);
  assert.doesNotMatch(formulaMarkup('$\\href{https://example.org}{x}$'), /<a |href=/);
});

test("an inline cursor enters explicitly, leaves either edge and keeps ordinary typing native", () => {
  assert.equal(formulaAction("Enter", false, false, false, false), "open");
  assert.equal(formulaAction("Escape", true, false, false, false), "close");
  assert.equal(formulaAction("ArrowLeft", true, true, false, false), "before");
  assert.equal(formulaAction("ArrowRight", true, false, true, false), "after");
  assert.equal(formulaAction("ArrowLeft", true, false, false, false), "native");
  assert.equal(formulaAction("ArrowLeft", true, false, false, true), "before");
  assert.equal(formulaAction("x", true, false, false, false), "native");
  assert.ok(cornerHandle(0) < .56 && cornerHandle(.25) > .9 && cornerHandle(1) < 1);
});
