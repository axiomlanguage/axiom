// A whole file drawn by the language of its ending (web/src/filedrawn.ts,
// docs/sketch/71-files-by-ending.axiom): SVG as a picture, Markdown as its page.
import assert from "node:assert/strict";
import { test } from "node:test";

const root = new URL("../", import.meta.url).pathname;
const { drawingOf, svgAddress } = await import(`${root}out/web/filedrawn.js`);

test("a file is drawn by the language its ending names, and by none for other endings", () => {
  assert.deepEqual(drawingOf("assets/logo/axiom-logo-stacked.svg"), { language: "Svg", way: "svg" });
  assert.deepEqual(drawingOf("docs/Language.MD"), { language: "Markdown", way: "docs" });
  for (const path of ["web/app.ts", "README", ".svg", "svg", "a.svg.txt", "work.axiom"]) assert.equal(drawingOf(path), null, path);
});

test("an SVG is shown as the address of a picture, never as markup, whatever it holds", () => {
  const text = '<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script><text>Grüße</text></svg>';
  const address = svgAddress(text);
  assert.match(address, /^data:image\/svg\+xml;base64,[A-Za-z0-9+/=]+$/);
  assert.equal(new TextDecoder().decode(Buffer.from(address.split(",")[1], "base64")), text);
});
