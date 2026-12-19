// The public page (site/) hosts two views of the editor as compiled modules: the node canvas
// and the Model view. Only the files scripts/build-site.mjs copies are on the page, so what
// those modules import, and the rules it cuts out of web/style.css, have to stay what the
// page carries.
import { strict as assert } from "node:assert";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { fileURLToPath } from "node:url";

const root = fileURLToPath(new URL("..", import.meta.url));
const read = path => readFileSync(`${root}${path}`, "utf8");
const imports = path => [...read(path).matchAll(/^\s*(?:import|export)\b[^;]*?\bfrom\s*["']([^"']+)["']|\bimport\(\s*["']([^"']+)["']\s*\)/gm)].map(m => m[1] ?? m[2]);

test("the modules of the editor that the page hosts import only each other", () => {
  const copied = /for \(const file of \[([^\]]+)\]\) \{\n\s*if \(!existsSync\(join\(root, 'out', 'web', file\)\)\)/.exec(read("scripts/build-site.mjs"));
  assert.ok(copied, "scripts/build-site.mjs lists the modules it copies from out/web");
  const files = [...copied[1].matchAll(/'([^']+)'/g)].map(m => m[1]);
  for (const name of ["canvas.js", "workflow.js", "solid.js", "model.js"]) assert.ok(files.includes(name), name);
  for (const file of files) for (const from of imports(`out/web/${file}`)) {
    assert.ok(files.includes(from.replace(/^\.\//, "")), `out/web/${file} imports ${from}, which the page does not carry`);
  }
});

test("the Model view is what site/solids.js asks for", async () => {
  const { Model } = await import(`${root}out/web/model.js`);
  assert.equal(typeof Model, "function");
  assert.equal(typeof Model.prototype.show, "function");
  assert.match(read("site/solids.js"), /new made\.Model\(root, \{ reveal, mark: /);
  // The view tells the text what it points at, and the text marks those lines.
  assert.match(read("site/solids.js"), /solid-part/);
  assert.ok(read("site/site.css").includes(".solid-field"));
});

test("the rules of both views are marked in web/style.css", () => {
  const css = read("web/style.css");
  const model = /\/\* model:begin[^\n]*\n([\s\S]*?)\/\* model:end \*\//.exec(css);
  const canvas = /\/\* canvas:begin[^\n]*\n([\s\S]*?)\/\* canvas:end \*\//.exec(css);
  assert.ok(model && canvas);
  for (const name of [".model-stage", ".model-picture", ".model-axes", ".model-foot", ".model-note"]) assert.ok(model[1].includes(name), name);
  // The bar of the Model view is the canvas's: those rules reach the page with canvas.css.
  for (const name of [".canvas-bar", ".canvas-tabs", ".canvas-tab", ".canvas-tool"]) assert.ok(canvas[1].includes(name), name);
});

test("the text of the homepage's 3D step builds a solid, and every shape of it has its place in the text", async () => {
  const { loadCore, solids } = await import(`${root}site/core.js`);
  await loadCore(readFileSync(`${root}out/src/axiom_core.wasm`));
  const figure = /<figure class="code" data-play data-file="([^"]+)" data-mode="model"><textarea>([\s\S]*?)<\/textarea>/.exec(read("site/index.html"));
  assert.ok(figure, "site/index.html has a text marked model");
  const text = figure[2].replace(/&amp;/g, "&").replace(/&lt;/g, "<").replace(/&gt;/g, ">");
  const found = solids(text, figure[1]), last = found.solids.at(-1);
  assert.ok(last?.tree && last.low && last.high, "the last solid of the text can be drawn");
  assert.deepEqual(found.solids.flatMap(solid => solid.notes), []);
  assert.ok(found.sources.length > 0);
  for (const source of found.sources) assert.equal(text.slice(source.start, source.end), source.name);
});

test("the homepage roadmap comes from the core and updates its dependency order", async () => {
  const { loadCore, deltas } = await import(`${root}site/core.js`);
  const { roadmapHtml } = await import(`${root}site/roadmap.js`);
  await loadCore(readFileSync(`${root}out/src/axiom_core.wasm`));
  const source = read("site/index.html");
  const example = /data-file="roadmap\.axiom" data-mode="roadmap"><textarea>([\s\S]*?)<\/textarea>/.exec(source);
  assert.ok(example);
  const parts = text => deltas(text, "roadmap.axiom").targets[0].parts.map(({ name, state }) => [name, state]);
  assert.deepEqual(parts(example[1]), [["Serve", "done"], ["Preview", "next"], ["Publish", "later"]]);
  assert.deepEqual(parts(example[1].replace("preview = todo", "preview = done")), [["Serve", "done"], ["Preview", "done"], ["Publish", "next"]]);
  assert.match(roadmapHtml(deltas(example[1])), /After Preview/);
  assert.match(source, /href="#ui"/);
  assert.match(source, /href="#roadmap"/);
});

test("the homepage UI workbench starts with valid Axiom and a useful gap diagnostic", async () => {
  const { loadCore, check, render } = await import(`${root}site/core.js`);
  await loadCore(readFileSync(`${root}out/src/axiom_core.wasm`));
  const example = /data-file="board\.axiom" data-mode="ui workbench"><textarea>([\s\S]*?)<\/textarea>/.exec(read("site/index.html"));
  assert.ok(example, "homepage design workbench has an editable example");
  const source = example[1].replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&amp;/g, "&");
  assert.match(render(source, "board.axiom").text, /Machines/);
  const invalid = source.replace("gap = lg", "gap = 1");
  const error = check(invalid, "braces", "board.axiom").find(item => item.code === "invalid-value");
  assert.ok(error);
  assert.match(invalid.split("\n")[error.line - 1], /gap = 1/);
  assert.match(error.message, /declared set for gap/);
});

test("an Icon is drawn as a downloadable SVG by the browser core", async () => {
  const { loadCore, pictures } = await import(`${root}site/core.js`);
  const { embedHtml } = await import(`${root}site/draw.js`);
  await loadCore(readFileSync(`${root}out/src/axiom_core.wasm`));
  const text = read("examples/icon.axiom");
  const [icon] = pictures(text, "icon.axiom").embeds;
  assert.equal(icon.name, "compass");
  assert.match(icon.svg, /^<svg xmlns=/);
  assert.equal((icon.svg.match(/<mask /g) ?? []).length, 2);
  const html = embedHtml([icon]);
  assert.match(html, /<img .+data:image\/svg\+xml,/);
  assert.match(html, /download="icon\.svg"/);
  assert.doesNotMatch(html, /<svg\b/);
});
