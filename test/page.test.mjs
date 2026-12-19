// The editor page is described in web/editor.axiom and carries the same values
// as built-in defaults (web/src/defaults.ts). They have to stay equal.
import { strict as assert } from "node:assert";
import { readdirSync, readFileSync } from "node:fs";
import { test } from "node:test";
import { fileURLToPath } from "node:url";

const root = fileURLToPath(new URL("..", import.meta.url));
const { analyze } = await import(`${root}out/src/core.js`);
const { inspectProjectConfiguration } = await import(`${root}out/src/projectConfiguration.js`);
const { DEFAULTS } = await import(`${root}out/web/defaults.js`);
const { palette, readable } = await import(`${root}out/web/ink.js`);

/** The config blocks of the project EditorPage in `text` as plain values, pointers followed. */
function described(text, projectName = "EditorPage") {
  const uri = "file:///web/editor.axiom";
  const snapshot = inspectProjectConfiguration(analyze([{ uri, group: "file:///web", text }]));
  const project = snapshot.projects.find(p => p.name === projectName);
  assert.ok(project, "missing project " + projectName);
  const whole = { kind: "object", entries: project.configuration };
  const inside = path => path.slice(1).reduce((value, name) => value?.entries?.find(e => e.name === name)?.value, whole);
  // A pointer out of the project (`-> Icons.folder` of axiom:icons) names a value the core hands out beside it.
  const at = target => target.uri === uri && target.path[0] === projectName ? inside(target.path)
    : snapshot.definitions.find(d => d.source.uri === target.uri && d.source.start === target.start
      && d.source.path.join(".") === target.path.join("."))?.value;
  const plain = value => {
    if (value.kind === "object") return Object.fromEntries(value.entries.map(e => [e.name, plain(e.value)]));
    if (value.kind === "number") return Number(value.text);
    if (value.kind === "state") return value.name;
    if (value.kind === "literal") return value.value;
    if (value.kind === "reference" && value.status === "resolved") return plain(at(value.targets[0]));
    throw new Error(`a value the page cannot read: ${JSON.stringify(value)}`);
  };
  return { values: plain(whole), findings: snapshot.findings };
}

const text = readFileSync(`${root}web/editor.axiom`, "utf8");

test("web/editor.axiom and the built-in defaults of the page are equal", () => {
  const { values, findings } = described(text);
  assert.deepEqual(findings.filter(f => f.severity === "error"), []);
  assert.deepEqual(values, DEFAULTS);
});

test("every family and colour the look names has a text in the design system", () => {
  const { values } = described(text);
  const { families, colours } = values.system;
  for (const name of [values.look.text.family, values.look.text.codeFamily]) assert.ok(families[name], name);
  const { light, dark, ink, code, findings } = values.look;
  const names = [...Object.values(light), ...Object.values(dark), ...Object.values(ink).map(i => i.hue),
    ...Object.entries({ ...code, ...findings }).filter(([k]) => k !== "contrast").map(([, v]) => v)];
  for (const name of names) assert.match(colours[name] ?? "", /^#[0-9a-f]{6}$/, name);
});

// Contrast, measured here on its own (WCAG 2), not with the code under test.
const channel = v => { const c = v / 255; return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4; };
const lum = hex => { const n = [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16)); return 0.2126 * channel(n[0]) + 0.7152 * channel(n[1]) + 0.0722 * channel(n[2]); };
const ratio = (a, b) => { const x = lum(a), y = lum(b); return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05); };
const hex = ({ r, g, b }) => "#" + [r, g, b].map(v => v.toString(16).padStart(2, "0")).join("");

/** The surfaces and text colours of one theme, with the contrast each text needs and where it can sit. */
function drawn(page, theme) {
  const result = palette(page.look, page.system.colours, theme);
  assert.ok(!("error" in result), result.error);
  const v = result.values;
  const below = ["card", "control", "hover", "control-hover", "chosen", ...Object.keys(v).filter(k => /^(tint|mark)-/.test(k))].map(k => v[k]);
  const { ink, code, findings } = page.look;
  const texts = [
    ["fg", ink.text.contrast, below], ["muted", ink.muted.contrast, below], ["faint", ink.faint.contrast, below], ["accent-ink", ink.accent.contrast, below],
    ["on-accent", ink.onAccent.contrast, [v.accent]],
    ...Object.keys(code).filter(k => k !== "contrast").map(k => [`c-${k}`, code.contrast, below]),
    ...Object.keys(findings).filter(k => k !== "contrast").map(k => [k, findings.contrast, below]),
  ];
  return { values: v, texts };
}

test("every text the page draws reaches its contrast on every surface it can sit on, in both themes", () => {
  for (const theme of ["light", "dark"]) {
    const { values, texts } = drawn(DEFAULTS, theme);
    for (const [name, level, surfaces] of texts) {
      assert.ok(level >= 4.5, name);
      for (const surface of surfaces) assert.ok(ratio(values[name], surface) >= level, `${theme} ${name} ${values[name]} on ${surface}: ${ratio(values[name], surface).toFixed(2)}`);
    }
  }
});

test("contrast 4.5 can be reached on every surface; 7 exactly where the formula says", () => {
  const hues = Object.values(DEFAULTS.system.colours).map(h => ({ r: parseInt(h.slice(1, 3), 16), g: parseInt(h.slice(3, 5), 16), b: parseInt(h.slice(5, 7), 16) }));
  for (let step = 0; step < 4096; step++) {
    // Every grey, and a grid of colours with 16 steps per channel.
    const surface = step < 256 ? { r: step, g: step, b: step } : { r: (step % 16) * 17, g: (Math.floor(step / 16) % 16) * 17, b: (Math.floor(step / 256) % 16) * 17 };
    const s = lum(hex(surface));
    for (const hue of hues) {
      const four = readable(hue, [surface], 4.5);
      assert.ok(four && ratio(hex(four), hex(surface)) >= 4.5, `4.5 on ${hex(surface)}`);
      const seven = readable(hue, [surface], 7);
      const reachable = s <= 1.05 / 7 - 0.05 || s >= 0.05 * 7 - 0.05;
      if (seven) assert.ok(ratio(hex(seven), hex(surface)) >= 7, `7 on ${hex(surface)}`);
      else assert.ok(!reachable, `7 is reachable on ${hex(surface)} but none was found`);
    }
  }
});

test("a hue that cannot reach its contrast makes the description unusable", () => {
  const page = structuredClone(DEFAULTS);
  page.system.colours[page.look.light.control] = "#777777";
  const result = palette(page.look, page.system.colours, "light");
  assert.ok("error" in result && /contrast 7/.test(result.error), JSON.stringify(result));
});

test("style.css names no colour of its own, and its defaults are what ink.ts computes", () => {
  const css = readFileSync(`${root}web/style.css`, "utf8");
  const rules = css.replace(/^:root \{[\s\S]*?\n\}\n@media \(prefers-color-scheme: dark\) \{\n  :root \{[\s\S]*?\n  \}\n\}\n/m, "");
  assert.notEqual(rules, css, "the two :root blocks were found");
  assert.doesNotMatch(rules.replace(/\/\*[\s\S]*?\*\//g, ""), /#[0-9a-f]{3,8}\b|rgba?\(|hsla?\(|oklch\(|color-mix\(|(?<![-\w])(white|black)(?![-\w])/i);
  for (const [theme, block] of [["light", css.split(/^:root \{\n/m)[1]], ["dark", css.split(/^  :root \{\n/m)[1]]]) {
    const set = Object.fromEntries([...block.split(/\n *\}/)[0].matchAll(/--([a-z-]+): ([^;]+);/g)].map(m => [m[1], m[2]]));
    const expected = palette(DEFAULTS.look, DEFAULTS.system.colours, theme).values;
    // The block holds the colours and, for light, the other defaults of the page (spaces, fonts).
    assert.deepEqual(Object.fromEntries(Object.keys(expected).map(key => [key, set[key]])), expected, theme);
    const colours = Object.keys(set).filter(key => /#[0-9a-f]{3,8}\b|color-mix\(/i.test(set[key]));
    assert.deepEqual(colours.filter(key => !(key in expected)), [], `${theme}: a colour the palette does not compute`);
  }
});

test("every icon the page draws is an icon of axiom:icons in the design system", () => {
  const { values } = described(text);
  const pages = ["app.ts", "files.ts", "tabs.ts", "ui.ts"].map(file => readFileSync(`${root}web/src/${file}`, "utf8")).join("\n");
  const used = new Set([...pages.matchAll(/(?:icon\(|labelled\([^,]+, |return |: |\? )"([a-zA-Z]+)"/g)].map(m => m[1]));
  for (const name of ["files", "branch", "nested", "indented", "stream", "both", "link", "reload", "chevron", "close", "folder",
    "folderOpen", "file", "axiomFile", "readme", "work", "roadmap", "sketch", "textFile", "ok", "problem", "caution", "hint", "locked", "saving", "search", "picture", "focus", "settings"]) {
    assert.ok(used.has(name), `the page uses the icon ${name}`);
  }
  const palettes = ["light", "dark"].map(theme => palette(values.look, values.system.colours, theme).values);
  for (const [name, shape] of Object.entries(values.system.icons)) {
    assert.match(shape, /^(<(path|circle|rect) [^<>]+\/>)+$/, name);
    assert.ok(text.split("\n").some(line => ["Icons", "ControlIcons"].some(pack => line.trim().startsWith(name + ": Svg = -> " + pack + "."))), name);
    for (const [, colour] of shape.matchAll(/var\(--([\w-]+)/g)) {
      for (const colours of palettes) assert.ok(colours[colour], name + " uses " + colour);
    }
  }
  assert.deepEqual(Object.keys(values.system.icons).sort(), [...used].filter(n => n in values.system.icons).sort());
});

test("a value is of its type: a colour, a font, a key and an icon that are none are errors", () => {
  for (const [from, to] of [
    ['black: Hex = "#000000"', 'black: Hex = "#00000"'],
    ['switchView: Key = "."', 'switchView: Key = "Enter"'],
    ["ui: FontStack = \"-apple-system", "ui: FontStack = \"x; color: red; -apple-system"],
    ["files: Svg = -> Icons.sidebar", "files: Svg = svg\"<script>alert(1)</script>\""],
    ["files: Svg = -> Icons.sidebar", "files: Svg = svg\"<path d='M0 0' onload='x()'/>\""],
  ]) {
    assert.ok(text.includes(from), from);
    const { findings } = inspectProjectConfiguration(analyze([{ uri: "file:///web/editor.axiom", group: "file:///web", text: text.replace(from, () => to) }]));
    assert.ok(findings.some(f => f.severity === "error"), to);
  }
  const own = described(text.replace("files: Svg = -> Icons.sidebar", () => "files: Svg = svg\"<circle cx='12' cy='12' r='9'/>\""));
  assert.equal(own.values.system.icons.files, "<circle cx='12' cy='12' r='9'/>");
});

test("a value follows the value it points to", () => {
  const moved = described(text.replace("gap: Space = 12", "gap: Space = 24"));
  assert.equal(moved.values.look.shape.gap, 24);
  assert.equal(moved.values.sidebar.indent, 24);
});

test("a value outside its set is an error, so the page keeps its last valid description", () => {
  for (const [from, to] of [["gap: Space = 12", "gap: Space = 13"], ["radius: Radius = 0", "radius: Radius = 13"], ["size: TextSize = 13", "size: TextSize = 16"], ["contrast: Contrast = 4.5", "contrast: Contrast = 3"], ["contrast: Contrast = 7", "contrast: Contrast = 4"]]) {
    const { findings } = described(text.replace(from, to));
    assert.ok(findings.some(f => f.severity === "error" && f.code === "invalid-value"), to);
  }
});

test("every module of the page is one of the files the binary embeds", () => {
  const embedded = readFileSync(`${root}crates/axiom-cli/src/build.spec.axiom`, "utf8");
  assert.ok(embedded.includes('"math-katex.js"'), "the copied KaTeX module must also be embedded");
  for (const file of readdirSync(`${root}web/src`).filter(name => name.endsWith(".ts") && !name.endsWith(".d.ts"))) {
    // The view of `axiom mcp` is no module of the page: its script is written into a page of its own.
    const built = file === "mcp-view.ts" ? "mcp-view.html" : file.replace(/\.ts$/, ".js");
    assert.ok(embedded.includes(`"${built}"`), `${built} is not in editorAssets of build.spec.axiom: axiom serve would answer 404 for it`);
  }
});

test("the icon of a file says what the file is for", async () => {
  const { fileIcon } = await import(`${root}out/web/files.js`);
  const icons = Object.fromEntries(["README.axiom", "apps/chat/work.axiom", "roadmap.ax", "notes/sketch/31-combinations.axiom", "sketch/idea.axiom",
    "examples/routes.axiom", "short.ax", "docs/guide.md", "notes.txt", "logo.svg", "docs/README.md", "workshop.axiom"].map(path => [path, fileIcon(path)]));
  assert.deepEqual(icons, {
    "README.axiom": "readme", "apps/chat/work.axiom": "work", "roadmap.ax": "roadmap",
    "notes/sketch/31-combinations.axiom": "sketch", "sketch/idea.axiom": "sketch",
    "examples/routes.axiom": "axiomFile", "short.ax": "axiomFile", "docs/guide.md": "markdownFile", "notes.txt": "textFile",
    "logo.svg": "svgFile", "docs/README.md": "readme", "workshop.axiom": "axiomFile",
  });
});

test("the file list and tabs distinguish file types, including compound names and upper case", async () => {
  const { fileIcon } = await import(`${root}out/web/files.js`);
  const cases = {
    "map.ts": "typeScript", "map.d.TS": "typeScript", "src/view.tsx": "reactFile", "sketch/app.mjs": "javaScript",
    "main.rs": "rustFile", "lib.rs/main.swift": "swiftFile", "data.json": "jsonFile", "config.yml": "yamlFile",
    "ui/tsconfig.json": "configFile", "ui/package.json": "packageFile", "CMakeLists.txt": "buildFile",
    "sketch/README.ax": "readme", "axiom:/ui.axiom": "axiomFile", "notes/sketches/file.ax": "axiomFile",
    "file.unknown": "file", "folder.ts/other": "file", "constructor": "file", "a.constructor": "file", ".ts": "file",
  };
  for (const [path, name] of Object.entries(cases)) assert.equal(fileIcon(path), name, path);
  const drawings = ["README.axiom", "notes.axiom", "work.ax", "roadmap.ax", "sketch/idea.ax", "map.ts", "map.js", "view.tsx"];
  assert.equal(new Set(drawings.map(path => DEFAULTS.system.icons[fileIcon(path)])).size, drawings.length);
});

test("every code file the editor serves has a drawing beyond the unknown file", async () => {
  const { fileIcon } = await import(`${root}out/web/files.js`);
  const { checkedSeed, compiler, sources: compilerFiles } = await import("../compiler/bootstrap.mjs");
  const { runAxiom } = await import("../compiler/wasm-host.mjs");
  const entry = "crates/axiom-cli/tests/file-list.ax";
  const sources = [entry, "crates/axiom-cli/src/commands.axiom", "compiler/import-policy.ax"];
  const files = new Map(sources.map(path => [path, readFileSync(root + path)]));
  const seed = await compiler(checkedSeed());
  const tool = await compiler(seed.compile(compilerFiles(true), "statements.ax"));
  const { status, output } = runAxiom(new WebAssembly.Module(tool.compile(files, entry)));
  assert.equal(status, 0);
  const paths = new TextDecoder().decode(output).trimEnd().split("\n");
  assert.equal(new Set(paths).size, 82);
  for (const path of paths) {
    const name = fileIcon(path);
    assert.notEqual(name, "file", path);
    assert.ok(DEFAULTS.system.icons[name], path + " uses " + name);
  }
});

test("names are listed by letters, with a number read as a number", async () => {
  const { byName } = await import(`${root}out/web/files.js`);
  const names = ["10-tree.axiom", "2-levels.axiom", "README.md", "1-kernel.axiom", "31-combinations.axiom", "work.axiom", "3-ui.axiom", "readme.axiom"];
  assert.deepEqual([...names].sort(byName), ["1-kernel.axiom", "2-levels.axiom", "3-ui.axiom", "10-tree.axiom", "31-combinations.axiom", "readme.axiom", "README.md", "work.axiom"]);
  assert.deepEqual([...names].reverse().sort(byName), [...names].sort(byName), "the same order whatever the start");
});

test("general icons and activity symbols resolve through the embedded icon library", () => {
  const example = readFileSync(root + "examples/project-icons.axiom", "utf8");
  const { values, findings } = described(example, "ReminderBoard");
  assert.deepEqual(findings.filter(f => f.code?.startsWith("missing-") || f.severity === "error"), []);
  const signs = values.signs;
  assert.equal(Object.keys(signs).length, 7);
  for (const value of Object.values(signs)) assert.match(value, /^<(?:g|path|circle|rect) /);
  assert.notEqual(signs.datePicker, signs.tasks);
  assert.notEqual(signs.overview, signs.reminder);
  assert.notEqual(signs.timer, signs.respond);
  assert.match(signs.filter, /^<path /);
});
