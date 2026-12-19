// A person's own notation in the served editor. Personal words and the folder default share one stored form.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const root = new URL("../", import.meta.url).pathname;
const core = await import(`${root}out/web/core.js`);
const bytes = readFileSync(`${root}out/src/axiom_core.wasm`);
globalThis.fetch = async () => new Response(bytes, { headers: { "content-type": "application/wasm" } });
await core.loadCore("axiom_core.wasm");

const stored = "Size = 0..10 | 20..30\nbill: List(Order) -> Invoices ! {Files}\n";

test("a file stored in signs is shown in words and stored again in signs", () => {
  core.notationsFrom(() => ({ shown: "en" }));
  const shown = core.translate("braces", stored, "braces", true);
  assert.equal(shown.target, "Size = 0 through 10 union 20 through 30\nbill: List(Order) to Invoices does {Files}\n");
  const back = core.translate("braces", shown.target, "braces");
  assert.equal(back.stored, stored);
  // `Invoice` on the second line stands later in the words than in the signs.
  const line = shown.targetMap[1];
  const at = stored.indexOf("Invoice") - stored.indexOf("bill");
  assert.equal(core.through(line.moves, at), shown.target.split("\n")[1].indexOf("Invoice"));
  assert.equal(core.through(line.moves, core.through(line.moves, at), true), at);
});

test("the folder chooses a view and all views store signs", () => {
  const folder = { uri: "file:///w/axiom.axiom", text: "Axiom {\n    notation = en\n}\n" };
  core.notationsFrom(() => ({ shown: "signs", folder }));
  const typed = core.translate("braces", "f: A -> B ! {}\n", "braces");
  assert.equal(typed.stored, "f: A -> B ! {}\n");
  core.notationsFrom(() => ({ shown: "folder", folder }));
  const opened = core.translate("braces", typed.stored, "braces", true);
  assert.equal(opened.target, "f: A to B does {}\n");
  assert.equal(core.translate("braces", opened.target, "braces").stored, typed.stored);
  assert.equal(typed.target, "f: A -> B ! {}\n");
  core.notationsFrom(() => ({ shown: "folder" }));
  assert.equal(core.translate("braces", stored, "braces").target, stored);
});

test("an operator word may be a value name", () => {
  // `to` is a name in a folder stored in signs; shown in words it is still a name.
  core.notationsFrom(() => ({ shown: "en" }));
  const opened = core.translate("braces", "x = to\n", "braces", true);
  assert.equal(opened.stored, "x = to\n");
  assert.equal(core.translate("braces", opened.target, "braces").stored, opened.stored);
  core.notationsFrom(() => ({ shown: "folder" }));
});

test("own words are shown and stored as their signs", () => {
  const own = { uri: "file:///~/.config/axiom/axiom.axiom", text: "Axiom {\n    notation = en\n    signs {\n        \"->\" = \"nach\"\n        \"|\" = \"oder\"\n    }\n}\n" };
  core.notationsFrom(() => ({ shown: own }));
  const shown = core.translate("braces", stored, "braces", true);
  assert.equal(shown.target, "Size = 0 through 10 oder 20 through 30\nbill: List(Order) nach Invoices does {Files}\n");
  // An inherited synonym would reopen as a different spelling.
  assert.equal(core.translate("braces", "f: A to B does {}\n", "braces").error.code, "notation-inverse");
  assert.equal(core.translate("braces", shown.target, "braces").stored, stored);
  core.notationsFrom(() => ({ shown: "folder" }));
});

test("personal views recover exactly one common file in both directions", () => {
  const file = 'plus: Integer = 1 + 2\nA = {1} | {2}\nx = plus\ns = "plus | union" // plus\n';
  const custom = { uri: "file:///settings/axiom.axiom", text: 'Axiom { signs { "|" = "merge", "+" = "add" } }' };
  for (const [shown, add, union] of [["signs", "+", "|"], ["en", "plus", "union"], [custom, "add", "merge"]]) {
    core.notationsFrom(() => ({ shown }));
    const view = file.replace("1 + 2", `1 ${add} 2`).replace("{1} |", `{1} ${union}`);
    assert.equal(core.translate("braces", file, "braces", true).target, view);
    const edited = view.replace("2}", "7}");
    const saved = core.translate("braces", edited, "braces");
    assert.equal(saved.stored, file.replace("2}", "7}"));
    assert.equal(core.translate("braces", saved.stored, "braces", true).target, edited);
  }
  core.notationsFrom(() => ({ shown: "folder" }));
});

test("renaming union preserves spacing around unchanged ranges", () => {
  const file = "Cold = ..0\nSize = 1 .. 3 | 7..9\n";
  try {
    for (const word of ["either", "oder"]) {
      const shown = { uri: "file:///axiom.axiom", text: 'Axiom {\n signs {\n  "|" = "' + word + '"\n }\n}' };
      core.notationsFrom(() => ({ shown }));
      const view = core.translate("braces", file, "braces", true);
      assert.equal(view.target, file.replace("|", word));
      assert.equal(core.translate("braces", view.target, "braces").stored, file);
    }
  } finally {
    core.notationsFrom(() => ({ shown: "folder" }));
  }
});

test("switching profiles is reversible through the common file for all 18 operators", () => {
  const signs = ["|", "&", "\\", "->", "!", "=>", "..", "+", "-", "*", "/", "%", "==", "!=", "<", "<=", ">", ">="];
  const profile = prefix => ({
    uri: "file:///settings/axiom.axiom",
    text: "Axiom {\n signs {\n" + signs.map((sign, i) =>
      '  ' + JSON.stringify(sign) + ' = "' + prefix + i + '"').join("\n") + "\n }\n}",
  });
  const file = signs.map((sign, i) => "x" + i + " = " + (sign === ".." ? "1..2" : "1 " + sign + " 2") + "\n").join("");
  try {
    let bytes = file;
    for (const prefix of ["first", "second", "first"]) {
      core.notationsFrom(() => ({ shown: profile(prefix) }));
      const view = core.translate("braces", bytes, "braces", true);
      assert.equal(view.target, signs.map((_, i) => "x" + i + " = 1 " + prefix + i + " 2\n").join(""));
      bytes = core.translate("braces", view.target, "braces").stored;
      assert.equal(bytes, file);
    }
  } finally {
    core.notationsFrom(() => ({ shown: "folder" }));
  }
});

test("ambiguous mappings never publish a stored text", () => {
  for (const words of ['"|" = "merge", "|" = "either"', '"|" = {"merge", "either"}', '"|" = "merge", "&" = "merge"']) {
    const profile = { uri: "file:///settings/axiom.axiom", text: `Axiom { signs { ${words} } }` };
    core.notationsFrom(() => ({ shown: profile }));
    const bad = core.translate("braces", "X = A merge B\n", "braces");
    assert.equal(bad.error.code, "notation-inverse");
    assert.equal(bad.stored, undefined);
  }
  core.notationsFrom(() => ({ shown: "en" }));
  assert.equal(core.translate("braces", "X = A | B\n", "braces").error.code, "notation-inverse");
  core.notationsFrom(() => ({ shown: "folder" }));
});

test("notation spans preserve UTF-16 around incomplete and private-use text", () => {
  core.notationsFrom(() => ({ shown: "en" }));
  try {
    for (const u of ["\ud800", "\udfff", "\u{f0000}", "\u{f0800}", "𐐀", "🐝"]) {
      const raw = `"🐝" ${u} | A -> B\n`;
      const shown = core.translate("braces", raw, "braces", true);
      assert.equal(shown.target, `"🐝" ${u} union A to B\n`);
      const moves = shown.targetMap[0].moves;
      assert.equal(core.through(moves, raw.indexOf("B")), shown.target.indexOf("B"));
      assert.equal(core.through(moves, shown.target.indexOf("B"), true), raw.indexOf("B"));
      assert.equal(core.translate("braces", shown.target, "braces").stored, raw);
    }
  } finally {
    core.notationsFrom(() => ({ shown: "folder" }));
  }
});

test("both generated editor maps agree on every position of a pair of changes", async () => {
  const extension = await import(`${root}out/src/notation-map.js`);
  const moves = [
    { fromStart: 1, fromEnd: 3, toStart: 2, toEnd: 10 },
    { fromStart: 5, fromEnd: 8, toStart: 12, toEnd: 13 },
  ];
  for (const [back, positions] of [
    [false, [0, 2, 3, 10, 11, 12, 13, 13, 13, 14]],
    [true, [0, 1, 1, 2, 3, 3, 3, 3, 3, 3, 3, 4, 5, 8, 9]],
  ]) {
    for (const [at, expected] of positions.entries()) {
      assert.equal(core.through(moves, at, back), expected);
      assert.equal(extension.mapPosition(moves, at, back), expected);
    }
  }
});

test("indexed cursor lookup agrees with a sequential scan at gaps, edges and interiors", async () => {
  const { mapPosition, lineIndex } = await import(`${root}out/src/notation-map.js`);
  const moves = [];
  let left = 0, right = 0;
  for (let n = 0; n < 200; n++) {
    const gap = n % 4;
    const fromStart = left + gap, toStart = right + gap + n % 2;
    left = fromStart + 1 + (7 * n) % 5;
    right = toStart + 1 + (3 * n) % 7;
    moves.push({ fromStart, fromEnd: left, toStart, toEnd: right });
  }
  function reference(pos, back) {
    let shift = 0;
    for (const m of moves) {
      const [start, end, dest, limit] = back
        ? [m.toStart, m.toEnd, m.fromStart, m.fromEnd]
        : [m.fromStart, m.fromEnd, m.toStart, m.toEnd];
      if (pos < start) break;
      if (pos < end) return Math.min(limit, dest + pos - start);
      shift = limit - end;
    }
    return pos + shift;
  }
  for (const back of [false, true]) {
    assert.equal(mapPosition([], 9, back), 9);
    for (let pos = 0; pos <= (back ? right : left) + 1; pos++) {
      const expected = reference(pos, back);
      assert.equal(mapPosition(moves, pos, back), expected);
      assert.equal(core.through(moves, pos, back), expected);
    }
  }
  const text = "🐝\n\n𐐀y\r\nend\n";
  const starts = [0, ...Array.from(text.matchAll(/\n/g), m => m.index + 1)];
  for (let pos = 0; pos <= text.length; pos++)
    assert.equal(lineIndex(starts, pos), text.slice(0, pos).split("\n").length - 1);
  assert.equal(lineIndex([], 10), 0);
});

test("a lookup halves the remaining interval and guards a missing array element", async () => {
  const { lineIndex, mapPosition } = await import(`${root}out/web/notation-map.js`);
  const n = 32768;
  let probes = 0;
  const moves = new Proxy(Array.from({ length: n }, (_, i) =>
    ({ fromStart: 3*i, fromEnd: 3*i+1, toStart: 5*i, toEnd: 5*i+3 })), {
    get(array, key, receiver) {
      if (typeof key === "string" && /^\d+$/.test(key)) probes++;
      return Reflect.get(array, key, receiver);
    }
  });
  for (const pos of [0, 1, n, 3*n]) {
    probes = 0;
    mapPosition(moves, pos, false);
    assert(probes > 0 && probes <= 17, String(probes));
  }
  assert.throws(() => lineIndex(Array(1), 0), RangeError);
});
