// The context menus (web/src/menu.ts) and the commands of the palette they are made of (web/src/app.ts).
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const root = new URL("../", import.meta.url).pathname;
const { MENUS, blockAt, entriesOf, placeMenu, partOf } = await import(`${root}out/web/menu.js`);

test("every entry of a menu is a command of the palette's list: one source, no second", () => {
  const app = readFileSync(`${root}web/src/app.ts`, "utf8");
  const body = app.slice(app.indexOf("function commands("), app.indexOf("/** A shortcut as written in web/features.axiom"));
  const names = new Set([...body.matchAll(/\{ name: "([^"]+)"/g)].map(found => found[1]));
  for (const [where, entries] of Object.entries(MENUS)) {
    for (const name of entries) if (name !== "-") assert.ok(names.has(name), `${where}: ${name} is no command`);
  }
  assert.deepEqual(MENUS.tab.filter(name => name !== "-"), ["Close tab", "Close other tabs", "Close tabs to the right", "Split right", "Split down", "Move to other group", "Show in the files", "Copy path"]);
});

test("a command that is not there leaves no gap, and no line stands first, last or twice", () => {
  const commands = [{ name: "A" }, { name: "C" }];
  assert.deepEqual(entriesOf(commands, ["-", "A", "-", "B", "-", "C", "-"]), [{ name: "A" }, "-", { name: "C" }]);
  assert.deepEqual(entriesOf(commands, ["B", "-"]), []);
});

test("the menu stays inside the window: to the left of the pointer or up where it would leave it", () => {
  const room = { width: 800, height: 600 }, size = { width: 200, height: 300 };
  assert.deepEqual(placeMenu(10, 20, size, room), { left: 10, top: 20 });
  assert.deepEqual(placeMenu(700, 20, size, room), { left: 500, top: 20 });
  assert.deepEqual(placeMenu(10, 500, size, room), { left: 10, top: 296 });
});

test("a pressed part of the UI preview is found in the text of the instance it is drawn from", () => {
  const text = 'Column Page {\n    title = "x"\n    Row Keys {\n        Button Add {\n            label = "Add"\n        }\n        Button Reset\n    }\n}\n';
  const page = { start: 0, end: text.length };
  const add = partOf(text, page.start, page.end, "Page.Keys.Add");
  assert.equal(text.slice(add.start, add.end), '        Button Add {\n            label = "Add"\n        }');
  const reset = partOf(text, page.start, page.end, "Page.Keys.Reset");
  assert.equal(text.slice(reset.start, reset.end), "        Button Reset");
  const keys = partOf(text, page.start, page.end, "Page.Keys.Missing");
  assert.ok(text.slice(keys.start, keys.end).startsWith("    Row Keys {"));
  assert.deepEqual(partOf(text, page.start, page.end, "Page"), page);
  // An instance named at its name is its whole block; a brace in a text does not count.
  const named = 'a = 1\nColumn Page {\n    title = "{"\n}\nb = 2\n';
  const block = blockAt(named, named.indexOf("Page"));
  assert.equal(named.slice(block.start, block.end), 'Column Page {\n    title = "{"\n}');
});
