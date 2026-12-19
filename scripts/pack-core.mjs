// Packs the editor-independent core (WASM analysis + source-backed graph) as the
// npm tarball @axiomlanguage/axiom-core. Consumers vendor
// the tarball pinned by commit; nothing is published to a registry.
// Usage: npm run build && node scripts/pack-core.mjs [outDir]
import { execFileSync } from "node:child_process";
import { copyFileSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const outDir = resolve(process.argv[2] ?? join(root, "dist"));
const stage = join(root, "out", "axiom-core");
const files = ["graph", "core", "rustBridge", "analysisOwner", "imports", "syntax"];

const commit = execFileSync("git", ["rev-parse", "--short=12", "HEAD"], { cwd: root, encoding: "utf8" }).trim();
const dirty = execFileSync("git", ["status", "--porcelain", "--", "src", "crates", "compiler", "scripts/build-readers.mjs"], { cwd: root, encoding: "utf8" }).trim();
if (dirty) throw new Error("Core or reader sources have uncommitted changes; pack only committed sources");
const { version } = JSON.parse(readFileSync(join(root, "package.json"), "utf8"));

rmSync(stage, { recursive: true, force: true });
mkdirSync(stage, { recursive: true });
// Declarations next to the CommonJS output, for typed consumers.
execFileSync(process.execPath, [join(root, "node_modules/typescript/bin/tsc"), "-p", root, "--declaration", "--emitDeclarationOnly", "--outDir", join(stage, "types")], { stdio: "inherit" });
for (const name of files) {
  copyFileSync(join(root, "out/src", `${name}.js`), join(stage, `${name}.js`));
  copyFileSync(join(stage, "types/src", `${name}.d.ts`), join(stage, `${name}.d.ts`));
}
rmSync(join(stage, "types"), { recursive: true });
copyFileSync(join(root, "out/src/readers.js"), join(stage, "readers.js"));
copyFileSync(join(root, "out/src/axiom_core.wasm"), join(stage, "axiom_core.wasm"));
copyFileSync(join(root, "LICENSE"), join(stage, "LICENSE"));
writeFileSync(join(stage, "package.json"), `${JSON.stringify({
  name: "@axiomlanguage/axiom-core",
  version: `${version}-${commit}`,
  description: "Axiom language core (Rust/WASM analysis and source-backed graph) without editor dependencies.",
  license: "MIT",
  repository: "github:axiomlanguage/axiom",
  main: "graph.js",
  types: "graph.d.ts",
  exports: { ".": { types: "./graph.d.ts", default: "./graph.js" }, "./core": { types: "./core.d.ts", default: "./core.js" } },
  files: ["*.js", "*.d.ts", "axiom_core.wasm", "LICENSE"],
  axiom: { commit },
}, null, 2)}\n`);
mkdirSync(outDir, { recursive: true });
const tarball = execFileSync("npm", ["pack", "--silent", "--pack-destination", outDir], { cwd: stage, encoding: "utf8" }).trim().split("\n").at(-1);
console.log(join(outDir, tarball));
