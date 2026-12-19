// The state of the file in the bar (web/src/status.ts): a word or two, the
// whole sentence in its tooltip.
import assert from "node:assert/strict";
import { test } from "node:test";

const root = new URL("../", import.meta.url).pathname;
const { shortStatus } = await import(`${root}out/web/status.js`);

test("a short status is shown as it is, without its last full stop", () => {
  assert.equal(shortStatus("Saved", "Done"), "Saved");
  assert.equal(shortStatus("Saving…", "Done"), "Saving…");
  assert.equal(shortStatus("Playground: 2 errors.", "Done"), "Playground: 2 errors");
});

test("a long status shows what it says before its first colon, semicolon or full stop", () => {
  assert.equal(shortStatus("Read only: the standard library, imported as axiom:css, comes with the core.", "Note"), "Read only");
  assert.equal(shortStatus("Not saved: 3 errors. The last valid state is kept.", "Problem"), "Not saved");
  assert.equal(shortStatus("Opened; the file is not formatted yet and is saved formatted on the first edit.", "Done"), "Opened");
  assert.equal(shortStatus("The file changed on disk. Nothing was saved; reload it to continue.", "Problem"), "The file changed on disk");
});

test("a long status without a short lead shows the word it is given", () => {
  assert.equal(shortStatus("axiom:/css.axiom is not in this folder; this is README.axiom.", "Not in this folder"), "Not in this folder");
  assert.equal(shortStatus("docs/sketch/54-arrangement.axiom is gone from the folder. The text here is the last one read.", "File gone"), "File gone");
});
