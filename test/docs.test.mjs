// Markdown in Axiom (docs/sketch/53-languages.axiom): the core in
// WebAssembly writes the `doc` texts and the texts in Markdown of a file out
// as HTML, and shows a value typed `Markdown` (or `Doc`), when the pointer rests on
// its name, as that HTML; the editor's picture shows the docs as they read (web/src/docs.ts).
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const root = new URL("../", import.meta.url).pathname;
const { loadCore, docsOf, checkAll, valuesOf } = await import(`${root}out/web/core.js`);
const { docsHtml } = await import(`${root}out/web/docs.js`);
const { shapeOf } = await import(`${root}out/web/embeds.js`);

const bytes = readFileSync(`${root}out/src/axiom_core.wasm`);
globalThis.fetch = async () => new Response(bytes, { headers: { "content-type": "application/wasm" } });
await loadCore("axiom_core.wasm");

const shop = `import { Markdown, Doc } from "axiom:languages"

doc """
    # Shop
    Orders are **paid** before they are shipped.
"""

namespace Orders {
    doc "A list:\\n\\n- one\\n- two"

    notes: Markdown = markdown"""
        ## Notes
        See [the guide](https://example.org/guide).
    """

    plain: Doc = "<script>alert(1)</script> *kept as text*"
}
`;

test("the docs of a file are its doc texts and its texts in Markdown, as HTML, in order", () => {
  const docs = docsOf("file:///shop.axiom", shop);
  assert.deepEqual(docs.map(d => d.path), ["", "Orders", "Orders.notes"]);
  assert.equal(docs[0].html, "<h1>Shop</h1>\n<p>Orders are <strong>paid</strong> before they are shipped.</p>\n");
  assert.equal(docs[1].html, "<p>A list:</p>\n<ul>\n<li>one</li>\n<li>two</li>\n</ul>\n");
  assert.match(docs[2].html, /<h2>Notes<\/h2>/);
  assert.match(docs[2].html, /<a href="https:\/\/example.org\/guide" rel="noopener noreferrer">the guide<\/a>/);
  assert.equal(shop.slice(docs[1].start, docs[1].end), '"A list:\\n\\n- one\\n- two"');
});

test("a Markdown file is one text, written out whole", () => {
  const [doc] = docsOf("file:///guide.md", "# Guide\n\n| a | b |\n|---|---|\n| 1 | 2 |\n");
  assert.equal(doc.path, "");
  assert.match(doc.html, /<h1>Guide<\/h1>\n<table>/);
});

test("a value in Markdown is drawn as the HTML its language writes it as", () => {
  const { findings } = checkAll("file:///shop.axiom", shop);
  assert.deepEqual(findings.filter(f => f.severity === "error"), []);
  const notes = valuesOf("file:///shop.axiom", shop).find(value => value.name === "notes");
  assert.equal(notes.through, "html");
  assert.match(notes.shown, /^<div class="markdown">\n<h2>Notes<\/h2>/);
  assert.equal(shapeOf(notes).kind, "frame");
});

test("a text in another language is no Markdown", () => {
  const { findings } = checkAll("file:///x.axiom", `import { Markdown } from "axiom:languages"\nx: Markdown = json"{}"\n`);
  assert.deepEqual(findings.filter(f => f.severity === "error").map(f => f.code), ["invalid-value"]);
});

test("the picture of the docs names each part, marks the one at the caret and escapes the names", () => {
  const html = docsHtml([
    { path: "", start: 0, end: 10, html: "<p>a</p>\n" },
    { path: "<b>", start: 20, end: 30, html: "<p>b</p>\n" },
  ], 25, "shop.axiom");
  assert.match(html, /<button class="docs-path" type="button">shop.axiom<\/button>/);
  assert.match(html, /data-start="20" data-end="30" data-here>/);
  assert.match(html, /&#60;b&#62;/);
  assert.doesNotMatch(html, /data-start="0" data-end="10" data-here/);
  assert.match(docsHtml([], 0, "x.axiom"), /Nothing is documented here yet/);
});
