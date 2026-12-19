// The UI preview of the page (web/src/ui.ts, docs/sketch/47-components.axiom):
// the core in WebAssembly draws the instance at the caret by the `show` line
// of its type, with the standard library built in; the page puts the page
// into a frame in the light or dark of the editor and fits it into the panel.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const root = new URL("../", import.meta.url).pathname;
const { loadCore, previewOf, checkAll, renderShownOf } = await import(`${root}out/web/core.js`);
const { documentOf, fitZoom, stepZoom, ZOOMS, NOTHING, linkedSheets, withSheets, layoutFrames, zoomAt, fitView, stepView, MIN_ZOOM, MAX_ZOOM } = await import(`${root}out/web/ui.js`);

const bytes = readFileSync(`${root}out/src/axiom_core.wasm`);
globalThis.fetch = async () => new Response(bytes, { headers: { "content-type": "application/wasm" } });
await loadCore("axiom_core.wasm");

const uri = "file:///board.axiom";
const board = `import { Column, Row, Title, Button, Chip, Card, CardHeader } from "axiom:ui"

Column Board {
    gap = lg
    Row Head {
        Title "Machines"
        Button "Check all" {
            tone = accent
        }
    }
    Chip reachable {
        tone = good
    }
}

Card Second {
    CardHeader "Build server"
}
`;

test("a structure of the library is drawn by its Html, inside its frame", () => {
  const shown = previewOf(uri, board, [], 0);
  assert.deepEqual(shown.roots.map(r => `${r.type} ${r.name}`), ["Column Board", "Card Second"]);
  assert.equal(shown.chosen, 0);
  assert.equal(shown.embed.through, "Html");
  assert.deepEqual(shown.embed.notes, []);
  const html = shown.embed.shown;
  assert.match(html, /^<!doctype html>/);
  assert.match(html, /<title>Board<\/title>/);
  assert.match(html, /<h2 class="ax-title ax-size-md">Machines<\/h2>/);
  assert.match(html, /class="ax-button ax-solid ax-tone-accent ax-size-md ax-width-fit">Check all<\/button>/);
  assert.match(html, /ax-chip ax-soft ax-tone-good/);
});

test("the instance at the caret is drawn, and a change of the text is drawn at once", () => {
  const at = board.indexOf("Card Second") + 1;
  const second = previewOf(uri, board, [], at);
  assert.equal(second.chosen, 1);
  assert.match(second.embed.shown, /<strong>Build server<\/strong>/);
  const renamed = previewOf(uri, board.replace('"Machines"', '"Fleet"'), [], 0);
  assert.match(renamed.embed.shown, />Fleet<\/h2>/);
});

test("the library is no missing import, and a wrong value of a component is a finding", () => {
  const ok = checkAll(uri, board);
  assert.deepEqual(ok.findings.filter(f => f.severity !== "information").map(f => f.code), []);
  // A member the set does not have is a name that is missing (information, as every missing name).
  const wrong = checkAll(uri, board.replace("tone = good", "tone = green"));
  assert.deepEqual(wrong.findings.map(f => f.code), ["missing-reference"]);
});

test("a file with nothing a `show` line draws has nothing to preview", () => {
  const shown = previewOf(uri, "Box\nBox One\n", [], 0);
  assert.deepEqual(shown.roots, []);
  assert.equal(shown.embed, null);
  assert.match(NOTHING, /axiom:ui/);
});

test("the page of a frame follows the editor's light or dark and says its size", () => {
  const page = documentOf("<!doctype html><html><head><style>:root{color-scheme:light dark}</style></head><body><p>x</p></body></html>", "dark");
  const at = page.indexOf(":root{color-scheme:dark}");
  assert.ok(at > page.indexOf(":root{color-scheme:light dark}"), "the editor's scheme is said after the page's own");
  assert.ok(at < page.indexOf("</body>"));
  assert.match(page, /axiom: "size"/);
  // A text that is no page is put into one, as wide as it is: its frame on the canvas hugs it.
  assert.match(documentOf("<b>hi</b>", "light"), /^<!doctype html><meta charset="utf-8"><style>body\{width:max-content;max-width:1200px\}<\/style><body><b>hi<\/b><style>:root\{color-scheme:light\}<\/style>/);
});

test("Fit is never larger than 100 %, and the steps of the zoom stop at their ends", () => {
  assert.equal(fitZoom({ width: 400, height: 300 }, { width: 1000, height: 1000 }), 1);
  assert.equal(fitZoom({ width: 400, height: 952 }, { width: 448, height: 524 }), 0.5);
  assert.equal(fitZoom({ width: 400, height: 100000 }, { width: 448, height: 524 }), ZOOMS[0]);
  assert.equal(stepZoom(1, 1), 1.1);
  assert.equal(stepZoom(1, -1), 0.9);
  assert.equal(stepZoom(0.63, 1), 0.67);
  assert.equal(stepZoom(0.63, -1), 0.5);
  assert.equal(stepZoom(2, 1), 2);
  assert.equal(stepZoom(0.25, -1), 0.25);
});

test("every example of examples/ui with a structure is drawn by the preview", () => {
  const read = name => ({ uri: `file:///ui/${name}.axiom`, text: readFileSync(`${root}examples/ui/${name}.axiom`, "utf8") });
  const files = ["elements", "html", "swiftui", "board", "components"].map(read);
  // The board in words of its own: its `show` line says Html of html.axiom draws a Page.
  const board = previewOf("file:///ui/board.axiom", files[3].text, files.filter(f => f.uri !== "file:///ui/board.axiom"), 0);
  assert.deepEqual(board.roots.map(r => `${r.type} ${r.name}`), ["Page Fallback"]);
  assert.equal(board.embed.through, "Html");
  assert.deepEqual(board.embed.notes, []);
  assert.match(board.embed.shown, /<title>Fallback<\/title>/);
  assert.match(board.embed.shown, /3 machines, 1 &lt;unreachable&gt;/);
  // The gallery of the library.
  const gallery = previewOf("file:///ui/components.axiom", files[4].text, [], 0);
  assert.deepEqual(gallery.roots.map(r => `${r.type} ${r.name}`), ["Column Gallery"]);
  assert.equal(gallery.embed.through, "Html");
  assert.deepEqual(gallery.embed.notes, []);
});

// The frame has no network: a style sheet the page links to is read from the
// folder and put into the page, and one written in Axiom is written out first.
test("a page's linked style sheets of the folder are put into it", () => {
  const page = '<head><link rel="stylesheet" href="style.css"><link rel=stylesheet href="../up.css"><link rel="stylesheet" href="https://example.org/x.css"><link rel="icon" href="i.css"></head>';
  assert.deepEqual(linkedSheets(page, "web/shell.axiom").map(s => s.path), ["web/style.css", "up.css"]);
  const asked = [];
  const dressed = withSheets(page, "web/shell.axiom", path => { asked.push(path); return path === "web/style.css" ? "a { color: red }</style><b>" : undefined; });
  assert.deepEqual(asked, ["web/style.css", "up.css"]);
  assert.match(dressed, /<style data-sheet="web\/style.css">\na \{ color: red \}<\\\/style><b>\n<\/style>/);
  assert.ok(dressed.includes('href="../up.css"') && dressed.includes("https://example.org/x.css") && dressed.includes('rel="icon"'));
});

test("the editor's look, written in Axiom, is written out for the preview", () => {
  const text = readFileSync(`${root}web/style.axiom`, "utf8");
  const made = renderShownOf("file:///web/style.axiom", text);
  assert.equal(made.error, undefined);
  assert.equal(made.text, readFileSync(`${root}web/style.css`, "utf8"));
});

test("the canvas lays the frames side by side, zooms at the pointer and fits them all", () => {
  assert.deepEqual(layoutFrames([{ width: 300, height: 100 }, { width: 1280, height: 800 }, { width: 50, height: 20 }]), [{ x: 0, y: 0 }, { x: 380, y: 0 }, { x: 1740, y: 0 }]);
  // What is under the pointer stays under it.
  const view = { x: 40, y: 60, zoom: 0.5 }, point = { x: 240, y: 160 };
  const under = v => ({ x: (point.x - v.x) / v.zoom, y: (point.y - v.y) / v.zoom });
  const zoomed = zoomAt(view, point, 2);
  assert.equal(zoomed.zoom, 2);
  assert.deepEqual(under(zoomed), under(view));
  assert.equal(zoomAt(view, point, 100).zoom, MAX_ZOOM);
  assert.equal(zoomAt(view, point, 0).zoom, MIN_ZOOM);
  // Fit shows all of it, centred, never above 100 %.
  const fit = fitView({ x: 0, y: 0, width: 1280, height: 800 }, { width: 640, height: 600 });
  assert.ok(fit.zoom < 0.5 && fit.zoom > 0.4);
  assert.ok(Math.abs(fit.x - (640 - 1280 * fit.zoom) / 2) < 1e-9);
  assert.equal(fitView({ x: 0, y: 0, width: 100, height: 50 }, { width: 640, height: 600 }).zoom, 1);
  // Two pages side by side fit below the smallest step of the buttons.
  assert.ok(fitView({ x: 0, y: 0, width: 2640, height: 800 }, { width: 692, height: 600 }).zoom < ZOOMS[0]);
  assert.equal(stepView(2, 1), 2.5);
  assert.equal(stepView(0.2, -1), 0.16);
  assert.equal(stepView(0.2, 1), 0.25);
  assert.equal(stepView(1, 1), 1.1);
});

test("a component builds a Label from both fields of its parameter", () => {
  const source = `import { Column, Row, Label, Html } from "axiom:ui"
Case { result: Text }
mapping: Case -> Row ! {} = {
    c in Case => {
        return Row {
            Label c.name " -> " c.result
        }
    }
}
Column Cases {
    Case "pending" { result = "loading" }
}
`;
  const { embed } = previewOf(uri, source, [], source.indexOf("Column Cases"));
  assert.deepEqual(embed.notes, []);
  assert.match(embed.shown, />pending -&gt; loading<\/span>/);
});

test("an ordinary UI page hugs its controls, a Window keeps a screen", async () => {
  const { hugsContent, scrollView } = await import(`${root}out/web/ui.js`);
  const markup = previewOf(uri, board, [], 0).embed.shown;
  assert.ok(hugsContent(markup));
  assert.match(documentOf(markup, "dark"), /body\{width:max-content;max-width:1200px/);
  assert.equal(hugsContent("<html><body>custom</body></html>"), false);
  const screen = 'import { Window, Title } from "axiom:ui"\nWindow Screen { Title "Launch" }\n';
  assert.equal(hugsContent(previewOf(uri, screen, [], screen.indexOf('Screen')).embed.shown), false);
  const room = { width: 810, height: 502 };
  const bounds = { x: -120, y: 19, width: 796, height: 652 };
  const fitted = fitView(bounds, room);
  assert.deepEqual(scrollView(fitted, bounds, room, 4000, -10000), fitted);
  const enlarged = zoomAt(fitted, { x: 405, y: 251 }, 2);
  const scrolled = scrollView(enlarged, bounds, room, 10000, -4000);
  assert.equal(scrolled.x + (bounds.width + bounds.x) * 2, room.width - 24);
  assert.equal(scrolled.y + bounds.y * 2, 24 + 22);
});

test("appearance belongs to axiom:ui and is opt-in for every document", async () => {
  const { THEMES, FONTS } = await import(`${root}out/web/ui.js`);
  const library = readFileSync(`${root}lib/ui.axiom`, "utf8");
  const choices = name => library.match(new RegExp(name + " = [{]([^}]+)[}]"))[1].split(", ");
  assert.deepEqual(THEMES, choices("Theme"));
  assert.deepEqual(FONTS, choices("Typeface"));
  const source = readFileSync(`${root}examples/ui/appearance.axiom`, "utf8");
  const result = previewOf(uri, source, [], source.indexOf("Library"));
  assert.deepEqual(result.embed.notes, []);
  assert.match(result.embed.shown, /class="ax-palette-Pine ax-face-Avenir"/);
  for (const theme of THEMES.slice(1)) assert.ok(result.embed.shown.includes("data-ax-theme='" + theme + "'"));
  for (const name of FONTS.slice(1)) assert.ok(result.embed.shown.includes("data-ax-font='" + name + "'"));
  assert.doesNotMatch(previewOf(uri, board, [], 0).embed.shown, /class="ax-palette-/);
});
