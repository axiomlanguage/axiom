// The files around the open one in the served editor (web/src/around.ts,
// docs/sketch/51-around.axiom): which files its document holds, in which order,
// which start folded, and what of a file is shown.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const root = new URL("../", import.meta.url).pathname;
const core = await import(`${root}out/web/core.js`);
const { FileOrder } = await import(`${root}out/web/standing.js`);
const { documentOf, withoutImports } = await import(`${root}out/web/around.js`);

const bytes = readFileSync(`${root}out/src/axiom_core.wasm`);
globalThis.fetch = async () => new Response(bytes, { headers: { "content-type": "application/wasm" } });
await core.loadCore("axiom_core.wasm");

// The shape of the architecture model: a zone continued by its folder, sites and machines by theirs.
const model = {
  "types/zone.axiom": "Zone\n",
  "types/site.axiom": "Site\n",
  "types/machine.axiom": "Machine\n",
  "types/host.axiom": "Host\n",
  "private.axiom": "// The private platform.\nimport { Zone } from \"./types/zone.axiom\"\n\nZone private\n",
  "private/campus.axiom": "import { Site } from \"../types/site.axiom\"\n\nSite campus\n",
  "private/campus/compute.axiom": "import { Machine } from \"../../types/machine.axiom\"\n\nMachine compute\n",
  "private/home.axiom": "import {\n    Site\n} from \"../types/site.axiom\"\n\nSite home {\n    country = \"CH\"\n}\n",
  "private/home/bench.axiom": "import { Machine } from \"../../types/machine.axiom\"\n\nMachine bench\n",
  "private/home/pc.axiom": "import { Machine } from \"../../types/machine.axiom\"\n\nMachine pc\n",
  "private/home/pc/qa-pc.axiom": "import { Host } from \"../../../types/host.axiom\"\n\nHost qa_pc\n",
  "private/home/pi4.axiom": "import { Machine } from \"../../types/machine.axiom\"\n\nMachine pi4\n",
  "private/networks.axiom": "Network\n",
  "plan.axiom": "Plan\n",
};
const files = Object.keys(model).sort();
const order = new FileOrder(async path => model[path], core.standsIn, () => {});
await order.update(files);
const textOf = path => order.text(path);

/** The sections as lines: indented by depth, `*` for one that does not fold, `v`/`>` for open/folded, and its role. */
const drawn = sections => sections.map(s => `${"  ".repeat(s.depth)}${s.folds ? (s.open ? "v" : ">") : "*"} ${s.path} ${s.role}${s.lines.length ? ` (${s.lines.length})` : ""}`);

test("the document of a file is its whole instance; its owners and what stands in it are open, the rest folded", () => {
  assert.deepEqual(drawn(documentOf("private/home/pc.axiom", files, order.nesting, textOf)), [
    "* private.axiom before (2)",
    "  > private/campus.axiom before",
    "  * private/home.axiom before (3)",
    "    > private/home/bench.axiom before",
    "    * private/home/pc.axiom current",
    "      v private/home/pc/qa-pc.axiom after (1)",
    "    > private/home/pi4.axiom after",
    "  > private/networks.axiom after",
  ]);
});

test("the top owner's document holds everything under it, the first level open", () => {
  assert.deepEqual(drawn(documentOf("private.axiom", files, order.nesting, textOf)), [
    "* private.axiom current",
    "  v private/campus.axiom after (1)",
    "    v private/campus/compute.axiom after (1)",
    "  v private/home.axiom after (3)",
    "    v private/home/bench.axiom after (1)",
    "    v private/home/pc.axiom after (1)",
    "      v private/home/pc/qa-pc.axiom after (1)",
    "    v private/home/pi4.axiom after (1)",
    "  v private/networks.axiom after (1)",
  ]);
});

test("a fold by hand wins, except over the open file and what it stands in", () => {
  const folds = new Map([["private/campus.axiom", true], ["private/home/pc/qa-pc.axiom", false], ["private/home.axiom", false]]);
  assert.deepEqual(drawn(documentOf("private/home/pc.axiom", files, order.nesting, textOf, folds)), [
    "* private.axiom before (2)",
    "  v private/campus.axiom before (1)",
    "    > private/campus/compute.axiom before",
    "  * private/home.axiom before (3)",
    "    > private/home/bench.axiom before",
    "    * private/home/pc.axiom current",
    "      > private/home/pc/qa-pc.axiom after",
    "    > private/home/pi4.axiom after",
    "  > private/networks.axiom after",
  ]);
});

test("a file that no folder goes on with, and that stands in none, has no document", () => {
  assert.equal(documentOf("plan.axiom", files, order.nesting, textOf), null);
  assert.equal(documentOf("types/site.axiom", files, order.nesting, textOf), null);
});

test("a file is shown without its imports, each line with its number in the file", () => {
  assert.deepEqual(withoutImports(model["private/home.axiom"]), [
    { no: 4, text: "Site home {" },
    { no: 5, text: "    country = \"CH\"" },
    { no: 6, text: "}" },
  ]);
  assert.deepEqual(withoutImports(model["private.axiom"]), [
    { no: 0, text: "// The private platform." },
    { no: 3, text: "Zone private" },
  ]);
  assert.deepEqual(withoutImports("import \"./side.axiom\"\nA\n"), [{ no: 1, text: "A" }]);
});
