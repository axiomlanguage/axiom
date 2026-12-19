// The command palette (web/src/commands.ts) and its commands in web/src/app.ts.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const root = new URL("../", import.meta.url).pathname;
const { matchCommands } = await import(`${root}out/web/commands.js`);

const list = ["Find", "Replace", "Go to line", "Toggle comment", "Move line up", "Show or hide the files", "Filter files"].map(name => ({ name }));
const names = query => matchCommands(list, query).map(command => command.name);

test("every word typed is in the name; a name that starts with the query comes first", () => {
  assert.deepEqual(names(""), list.map(command => command.name));
  assert.deepEqual(names("fi"), ["Find", "Filter files", "Show or hide the files"]);
  assert.deepEqual(names("go line"), ["Go to line"]);
  assert.deepEqual(names("li"), ["Go to line", "Move line up"]);
  assert.deepEqual(names("zzz"), []);
});

test("every command of the palette names an entry of web/features.axiom, and says its shortcut as that entry does", () => {
  const app = readFileSync(`${root}web/src/app.ts`, "utf8");
  const features = readFileSync(`${root}web/features.axiom`, "utf8");
  const entries = new Map();
  for (const found of features.matchAll(/^\s*Feature (?:"([^"]+)"|(\w+)) \{\n((?:(?!^\s*\}).*\n)*)/gm)) {
    entries.set(found[1] ?? found[2], /key = "([^"]*)"/.exec(found[3])?.[1] ?? "");
  }
  const body = app.slice(app.indexOf("function commands("), app.indexOf("/** A shortcut as written in web/features.axiom"));
  const commands = [...body.matchAll(/\{ name: "([^"]+)", feature: "([^"]+)", key: ("[^"]*"|mod\(keys\.\w+\))/g)];
  assert.ok(commands.length >= 15, "the commands are read from app.ts");
  for (const [, name, feature, key] of commands) {
    assert.ok(entries.has(feature), `${name}: no entry ${feature} in web/features.axiom`);
    if (key.startsWith('"') && key !== '""') {
      assert.ok(entries.get(feature).includes(key.slice(1, -1)), `${name}: ${key} is not the shortcut of ${feature} (${entries.get(feature)})`);
    }
  }
  assert.ok(entries.has("Command palette"));
});
