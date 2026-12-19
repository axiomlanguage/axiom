// The settings of a folder as the extension holds its files to them
// (src/settings.ts, the bridge operation `settingsFindings`).
import { strict as assert } from "node:assert";
import { test } from "node:test";
import { analyze, documentModule, analyzeDocuments, parseSource, type Source } from "../src/core";
import { settingsFiles, settingsFindings } from "../src/settings";

const group = "file:///workspace";
const source = (name: string, text: string, root = group): Source => ({ uri: `${root}/${name}`, group: root, text });
const SETTINGS = `Axiom {
    language = de
    files = "^[a-z][a-z0-9-]*\\\\.(axiom|ax)$"
    names {
        set = PascalCase
        function = camelCase
    }
}
`;
const desk = "// The desk takes an order and gives it to the kitchen.\norder\nSave: order -> {saved, invalid}\n";
const said = (sources: Source[]) => Object.fromEntries([...settingsFindings(analyze(sources))].map(([uri, findings]) => [
  uri.slice(uri.lastIndexOf("/") + 1),
  findings.map(f => `${f.code} ${f.severity} ${sources.find(s => s.uri === uri)!.text.slice(f.start, f.end)}`)
]));

test("the files of a folder are held to its settings", () => {
  assert.deepEqual(said([source("axiom.axiom", SETTINGS), source("sub/OrderDesk.axiom", desk)]), {
    "OrderDesk.axiom": [
      "file-name error ",
      "language warning // The desk takes an order and gives it to the kitchen.",
      "name-case error order",
      "name-case error Save",
    ],
  });
  const kept = "// Der Tisch nimmt eine Bestellung an und gibt sie der Küche.\nOrder\nsave: Order -> {saved, invalid}\n";
  assert.deepEqual(said([source("axiom.axiom", SETTINGS), source("order-desk.axiom", kept)]), {});
});

test("a folder without settings asks nothing, and another folder's settings are not its own", () => {
  assert.deepEqual(said([source("sub/OrderDesk.axiom", desk)]), {});
  // A settings file below the root is a file like any other.
  assert.deepEqual(said([source("sub/axiom.axiom", SETTINGS), source("sub/OrderDesk.axiom", desk)]), {});
  const other = "file:///elsewhere";
  assert.deepEqual(Object.keys(said([source("axiom.axiom", SETTINGS), source("OrderDesk.axiom", desk, other)])), []);
});

test("axiom.ax is read when axiom.axiom says nothing, and a settings file is told what is wrong in it", () => {
  const files = settingsFiles(analyze([source("axiom.axiom", "Order\n"), source("axiom.ax", SETTINGS)]));
  assert.equal(files.get(group)?.source.uri, `${group}/axiom.ax`);
  const wrong = "Axiom {\n    language = fr\n    colour = red\n}\n";
  assert.deepEqual(said([source("axiom.axiom", wrong)]), {
    "axiom.axiom": ["settings-value error fr", "settings-unknown warning colour"],
  });
});

test("a Markdown document is not held to the settings", () => {
  const settings = source("axiom.axiom", SETTINGS), guide = source("Guide.md", "# The guide\n\nThis text is written in English and it stays that way.\n");
  const analysis = analyzeDocuments([parseSource(settings), documentModule(guide, "markdown")]);
  assert.deepEqual([...settingsFindings(analysis).keys()], []);
});
