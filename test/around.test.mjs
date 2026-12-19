// The files around the open one in the served editor (web/src/around.ts):
// which files its document holds, in which order,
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
  "infra.axiom": "// The shared platform.\nimport { Zone } from \"./types/zone.axiom\"\n\nZone infra\n",
  "infra/campus.axiom": "import { Site } from \"../types/site.axiom\"\n\nSite campus\n",
  "infra/campus/compute.axiom": "import { Machine } from \"../../types/machine.axiom\"\n\nMachine compute\n",
  "infra/lab.axiom": "import {\n    Site\n} from \"../types/site.axiom\"\n\nSite lab {\n    country = \"CH\"\n}\n",
  "infra/lab/bench.axiom": "import { Machine } from \"../../types/machine.axiom\"\n\nMachine bench\n",
  "infra/lab/pc.axiom": "import { Machine } from \"../../types/machine.axiom\"\n\nMachine pc\n",
  "infra/lab/pc/node-a.axiom": "import { Host } from \"../../../types/host.axiom\"\n\nHost node_a\n",
  "infra/lab/pi4.axiom": "import { Machine } from \"../../types/machine.axiom\"\n\nMachine pi4\n",
  "infra/networks.axiom": "Network\n",
  "plan.axiom": "Plan\n",
};
const files = Object.keys(model).sort();
const order = new FileOrder(async path => model[path], core.standsIn, () => {});
await order.update(files);
const textOf = path => order.text(path);

/** The sections as lines: indented by depth, `*` for one that does not fold, `v`/`>` for open/folded, and its role. */
const drawn = sections => sections.map(s => `${"  ".repeat(s.depth)}${s.folds ? (s.open ? "v" : ">") : "*"} ${s.path} ${s.role}${s.lines.length ? ` (${s.lines.length})` : ""}`);

test("the document of a file is its whole instance; its owners and what stands in it are open, the rest folded", () => {
  assert.deepEqual(drawn(documentOf("infra/lab/pc.axiom", files, order.nesting, textOf)), [
    "* infra.axiom before (2)",
    "  > infra/campus.axiom before",
    "  * infra/lab.axiom before (3)",
    "    > infra/lab/bench.axiom before",
    "    * infra/lab/pc.axiom current",
    "      v infra/lab/pc/node-a.axiom after (1)",
    "    > infra/lab/pi4.axiom after",
    "  > infra/networks.axiom after",
  ]);
});

test("the top owner's document holds everything under it, the first level open", () => {
  assert.deepEqual(drawn(documentOf("infra.axiom", files, order.nesting, textOf)), [
    "* infra.axiom current",
    "  v infra/campus.axiom after (1)",
    "    v infra/campus/compute.axiom after (1)",
    "  v infra/lab.axiom after (3)",
    "    v infra/lab/bench.axiom after (1)",
    "    v infra/lab/pc.axiom after (1)",
    "      v infra/lab/pc/node-a.axiom after (1)",
    "    v infra/lab/pi4.axiom after (1)",
    "  v infra/networks.axiom after (1)",
  ]);
});

test("a fold by hand wins, except over the open file and what it stands in", () => {
  const folds = new Map([["infra/campus.axiom", true], ["infra/lab/pc/node-a.axiom", false], ["infra/lab.axiom", false]]);
  assert.deepEqual(drawn(documentOf("infra/lab/pc.axiom", files, order.nesting, textOf, folds)), [
    "* infra.axiom before (2)",
    "  v infra/campus.axiom before (1)",
    "    > infra/campus/compute.axiom before",
    "  * infra/lab.axiom before (3)",
    "    > infra/lab/bench.axiom before",
    "    * infra/lab/pc.axiom current",
    "      > infra/lab/pc/node-a.axiom after",
    "    > infra/lab/pi4.axiom after",
    "  > infra/networks.axiom after",
  ]);
});

test("a file that no folder goes on with, and that stands in none, has no document", () => {
  assert.equal(documentOf("plan.axiom", files, order.nesting, textOf), null);
  assert.equal(documentOf("types/site.axiom", files, order.nesting, textOf), null);
});

test("a file is shown without its imports, each line with its number in the file", () => {
  assert.deepEqual(withoutImports(model["infra/lab.axiom"]), [
    { no: 4, text: "Site lab {" },
    { no: 5, text: "    country = \"CH\"" },
    { no: 6, text: "}" },
  ]);
  assert.deepEqual(withoutImports(model["infra.axiom"]), [
    { no: 0, text: "// The shared platform." },
    { no: 3, text: "Zone infra" },
  ]);
  assert.deepEqual(withoutImports("import \"./side.axiom\"\nA\n"), [{ no: 1, text: "A" }]);
});
