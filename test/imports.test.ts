import { strict as assert } from "node:assert";
import { test } from "node:test";
import { analyze, type Analysis, type Source } from "../src/core";
import { complete, highlights } from "../src/editor";
import { relativeFilePath } from "../src/imports";

const group = "file:///workspace";
const source = (file: string, text: string, root = group): Source => ({ uri: `${root}/${file}`, text, group: root });
const resolve = (a: Analysis, file: string, path: string[], scope: string[] = []) => a.resolve({ uri: `${group}/${file}`, group, scope, path, start: 0, end: 0 });
const findings = (a: Analysis, file: string) => a.findings.get(`${group}/${file}`)!;
function suggestions(text: string, others: Source[] = []) {
  const position = text.indexOf("¦"); assert.ok(position >= 0);
  const a = analyze([source("main.axiom", text.replace("¦", "")), ...others]);
  const model = a.documents[0]; return { a, model, position, items: complete(a, model, position) };
}
const api = source("api.axiom", 'Draft\neffect Storage\nMode = {fast, safe}\nproject Api {\n save: Draft → Mode ! {Storage}\n}\nproject Database {}\n');

test("Axiom definitions are local until imported; duplicate names in other files are not conflicts", () => {
  const a = analyze([source("main.axiom", "project App { uses Api }"), api, source("other.axiom", "project Api {}")]);
  assert.equal(resolve(a, "main.axiom", ["Api"]).length, 0);
  assert.ok(findings(a, "main.axiom").some(f => f.code === "missing-reference"));
  assert.ok(![...a.findings.values()].flat().some(f => f.code === "ambiguous-definition"));
});
test("named imports resolve the exact file, members and doc references", () => {
  const a = analyze([source("main.axiom", 'import { Api } from "./api.axiom"\nproject Web { uses Api; doc "$Api.save" }'), api, source("duplicate.axiom", "project Api {}")]);
  assert.equal(resolve(a, "main.axiom", ["Api"])[0]?.uri, api.uri);
  assert.equal(resolve(a, "main.axiom", ["Api", "save"], ["Web"])[0]?.name, "save");
  assert.deepEqual(findings(a, "main.axiom"), []);
});
test("aliased imports retain definition identity, without importing the original name", () => {
  const a = analyze([source("main.axiom", 'import { Api as Backend } from "./api.axiom"\nproject Web { uses Backend }'), api]);
  assert.equal(resolve(a, "main.axiom", ["Backend"])[0]?.name, "Api");
  assert.equal(resolve(a, "main.axiom", ["Backend", "save"])[0]?.uri, api.uri);
  assert.deepEqual(resolve(a, "main.axiom", ["Api"]), []);
});
test("namespace imports expose only the target file's own declarations", () => {
  const a = analyze([source("main.axiom", 'import * as Backend from "./api.axiom"\nuses Backend.Api\ndoc "$Backend.Api.save"'), api]);
  assert.equal(resolve(a, "main.axiom", ["Backend"])[0]?.uri, api.uri);
  assert.equal(resolve(a, "main.axiom", ["Backend", "Api", "save"])[0]?.name, "save");
  assert.deepEqual(findings(a, "main.axiom"), []);
});
test("imports from draft files remain unverified without invented names or namespaces", () => {
  const draft = source("draft.axiom", "@draft\nproject Api { save: Text -> Text }\n");
  for (const text of [
    'import { Api } from "./draft.axiom"\nuses Api',
    'import * as Future from "./draft.axiom"\nuses Future.Api'
  ]) {
    const a = analyze([source("main.axiom", text), draft]);
    const found = findings(a, "main.axiom");
    assert.ok(found.some(f => f.code === "unvalidated-import"));
    assert.ok(found.some(f => f.code === "unvalidated-reference"));
    assert.ok(!found.some(f => ["missing-import-name", "missing-reference"].includes(f.code)));
    assert.deepEqual(resolve(a, "main.axiom", [text.includes("Future") ? "Future" : "Api"]), []);
    assert.deepEqual(a.exportsOf(a.documents[1]), []);
    assert.deepEqual(findings(a, "draft.axiom"), []);
  }
  const { items } = suggestions('import { ¦ } from "./draft.axiom"', [draft]);
  assert.deepEqual(items, []);
});
test("a draft import collision is not reported as a missing reference", () => {
  const draft = source("draft.axiom", "@draft\nproject Api {}\n");
  const a = analyze([source("main.axiom", 'import { Api } from "./draft.axiom"\nproject Api {}\nuses Api'), draft]);
  assert.ok(findings(a, "main.axiom").some(f => f.code === "ambiguous-import"));
  assert.ok(!findings(a, "main.axiom").some(f => f.code === "missing-reference"));
});
test("a state assigned under a draft constraint stays unverified, not missing", () => {
  const draft = source("draft.axiom", "@draft\nMode = {fast, safe}\n");
  const a = analyze([source("main.axiom", 'import { Mode } from "./draft.axiom"\nmode: Mode = safe'), draft]);
  assert.ok(findings(a, "main.axiom").some(f => f.code === "unvalidated-value" && f.message.includes("safe")));
  assert.ok(!findings(a, "main.axiom").some(f => f.code === "missing-reference"));
});
test("multiline named lists, trailing commas, single quotes and semicolon work", () => {
  const a = analyze([source("main.axiom", "import {\n Api,\n Mode as RunMode,\n} from './api.axiom';\nmode: RunMode = safe"), api]);
  assert.deepEqual(findings(a, "main.axiom"), []);
  assert.equal(resolve(a, "main.axiom", ["RunMode"])[0]?.name, "Mode");
});
test("missing import file and missing exported names are informational", () => {
  const a = analyze([source("main.axiom", 'import { Api } from "./missing.axiom"\nimport { Unknown } from "./api.axiom"\nuses Api'), api]);
  assert.ok(findings(a, "main.axiom").some(f => f.code === "missing-import"));
  assert.ok(findings(a, "main.axiom").some(f => f.code === "missing-import-name"));
  assert.ok(findings(a, "main.axiom").every(f => f.severity === "information"));
});
for (const text of ['import ', 'import {', 'import { Api }', 'import { Api } from "./', 'import * as ']) {
  test(`incomplete or unsupported import stays visible: ${text}`, () => {
    const a = analyze([source("main.axiom", text), api]);
    assert.ok(findings(a, "main.axiom").some(f => f.code === "open-import"));
    assert.ok(findings(a, "main.axiom").every(f => f.severity === "information"));
  });
}
test("a default import from a Axiom module is visible but unsupported", () => {
  const a = analyze([source("main.axiom", 'import Api from "./api.axiom"\ndoc Api'), api]);
  assert.ok(findings(a, "main.axiom").some(f => f.code === "document-import-form"));
  assert.deepEqual(resolve(a, "main.axiom", ["Api"]), []);
});

test("Markdown and MDX are opaque document modules imported by default", () => {
  const overview = source("overview.md", "# Overview\n\nproject NotSource {}\n$NotAReference\n");
  const details = source("details.mdx", "export const x = 1\n<Component />\n");
  const a = analyze([
    source("main.axiom", 'import Overview from "./overview.md"\nimport Details from "./details.mdx"\ndoc Overview\ndoc Details'),
    overview,
    details
  ]);
  const docResolve = (name: string) => a.resolve({ uri: source("main.axiom", "").uri, group, scope: [], path: [name], start: 0, end: 0, role: "doc" });
  assert.equal(docResolve("Overview")[0]?.kind, "document");
  assert.equal(docResolve("Overview")[0]?.uri, overview.uri);
  assert.equal(docResolve("Details")[0]?.uri, details.uri);
  assert.deepEqual(resolve(a, "main.axiom", ["Overview"]), []);
  assert.deepEqual(findings(a, "main.axiom"), []);
  const md = a.documents.find(d => d.source.uri === overview.uri)!;
  const mdx = a.documents.find(d => d.source.uri === details.uri)!;
  assert.equal(md.document?.format, "markdown");
  assert.equal(mdx.document?.format, "mdx");
  assert.deepEqual(md.declarations, []);
  assert.deepEqual(md.references, []);
  assert.deepEqual(mdx.declarations, []);
  assert.deepEqual(mdx.references, []);
});

test("named or namespace imports from document modules stay informational", () => {
  const overview = source("overview.md", "# Overview");
  for (const text of [
    'import { Overview } from "./overview.md"',
    'import * as Overview from "./overview.md"'
  ]) {
    const a = analyze([source("main.axiom", text), overview]);
    assert.ok(findings(a, "main.axiom").some(f => f.code === "document-import-form"));
    assert.ok(findings(a, "main.axiom").every(f => f.severity === "information"));
  }
});

test("doc completion offers imported document modules only", () => {
  const overview = source("overview.md", "# Overview");
  const { items } = suggestions('import Overview from "./overview.md"\nimport { Api } from "./api.axiom"\ndoc ¦', [overview, api]);
  assert.deepEqual(items.map(i => i.label), ["Overview"]);
});

test("import path completion includes Markdown and MDX document modules", () => {
  const overview = source("docs/overview.md", "# Overview");
  const details = source("docs/details.mdx", "# Details");
  const { items } = suggestions('import Docs from "./docs/¦"', [overview, details, api]);
  assert.ok(items.some(i => i.label === "./docs/details.mdx"));
  assert.ok(items.some(i => i.label === "./docs/overview.md"));
});

test("document module aliases are semantic references, not usable architecture targets", () => {
  const overview = source("overview.md", "# Overview");
  const text = 'import Overview from "./overview.md"\ndoc Overview\nproject App { uses Overview }';
  const a = analyze([source("main.axiom", text), overview]);
  assert.ok(findings(a, "main.axiom").some(f => f.code === "missing-reference" && f.message.includes("Overview")));
  const h = highlights(a, a.documents[0]);
  assert.ok(h.some(t => text.slice(t.start, t.end) === "Overview" && t.type === "namespace"));
});

test("nested imports are not silently promoted to file scope", () => {
  const a = analyze([source("main.axiom", 'project App { import { Api } from "./api.axiom"\n uses Api }'), api]);
  assert.ok(findings(a, "main.axiom").some(f => f.code === "import-scope"));
  assert.deepEqual(resolve(a, "main.axiom", ["Api"], ["App"]), []);
});
for (const path of ['api.axiom','https://example.org/api.axiom','/api.axiom','node:fs','./api.json','../../outside.axiom']) {
  test(`unsupported or outside-root target does not fetch or resolve: ${path}`, () => {
    const a = analyze([source("main.axiom", `import { Api } from ${JSON.stringify(path)}`), api, source("outside.axiom", "project Api {}", "file:///")]);
    assert.ok(findings(a, "main.axiom").length);
    assert.deepEqual(resolve(a, "main.axiom", ["Api"]), []);
  });
}
test("different workspace groups cannot be crossed even with an exact matching URI", () => {
  const a = analyze([source("main.axiom", 'import { Api } from "./api.axiom"'), { ...api, group: "another-root" }]);
  assert.deepEqual(resolve(a, "main.axiom", ["Api"]), []);
  assert.ok(findings(a, "main.axiom").some(f => f.code === "missing-import"));
});
test("relative parent paths, spaces and filename role suffixes are exact", () => {
  const target = source("shared/api%20model.arch.axiom", "project Api {}");
  const a = analyze([source("plans/migration.plan.axiom", 'import { Api } from "../shared/api model.arch.axiom"\nuses Api'), target]);
  assert.equal(resolve(a, "plans/migration.plan.axiom", ["Api"])[0]?.uri, target.uri);
  assert.equal(relativeFilePath(a.documents[0].source.uri, target.uri), "../shared/api model.arch.axiom");
});
test("cyclic imports of local definitions terminate without execution or re-export", () => {
  const a = analyze([source("a.axiom", 'import { B } from "./b.axiom"\nproject A { uses B }'), source("b.axiom", 'import { A } from "./a.axiom"\nproject B { uses A }'), source("main.axiom", 'import { B } from "./a.axiom"')]);
  assert.deepEqual(findings(a, "a.axiom"), []); assert.deepEqual(findings(a, "b.axiom"), []);
  assert.ok(findings(a, "main.axiom").some(f => f.code === "missing-import-name"));
});
test("local inner names shadow imports, including missing members", () => {
  const a = analyze([source("main.axiom", 'import { Api } from "./api.axiom"\nproject App { project Api {}\nuses Api.save }'), api]);
  assert.deepEqual(resolve(a, "main.axiom", ["Api", "save"], ["App"]), []);
});
test("colliding imported aliases remain ambiguous", () => {
  const a = analyze([source("main.axiom", 'import { Api as Target, Database as Target } from "./api.axiom"\nuses Target.save'), api]);
  assert.ok(findings(a, "main.axiom").some(f => f.code === "ambiguous-import"));
  assert.deepEqual(resolve(a, "main.axiom", ["Target", "save"]), []);
});
test("type/effect imports and finite values use the same resolver", () => {
  const a = analyze([source("main.axiom", 'import { Draft, Storage, Mode as RunMode } from "./api.axiom"\nf: Draft → RunMode ! {Storage}\nmode: RunMode = safe\nwrong: RunMode = 42'), api]);
  assert.equal(findings(a, "main.axiom").length, 1);
  assert.equal(findings(a, "main.axiom")[0].code, "invalid-value");
});
test("finite domain evaluation tracks both file and name identity", () => {
  const a = analyze([source("main.axiom", 'import { Mode } from "./left.axiom"\nx: Mode = safe'), source("left.axiom", 'import { Mode as Other } from "./right.axiom"\nMode = Other'), source("right.axiom", 'Mode = {safe}')]);
  assert.deepEqual(findings(a, "main.axiom"), []);
  const d = a.documents[0].declarations[0]; assert.deepEqual(a.finiteValues(d.annotation!, d), ["safe"]);
});
test(".pseudo legacy drafts keep ambient lookup, but do not leak .axiom definitions", () => {
  const a = analyze([source("old.pseudo", 'project Web { uses Api }'), source("api.pseudo", 'project Api {}'), source("api.axiom", 'project Api {}')]);
  assert.deepEqual(findings(a, "old.pseudo"), []);
  assert.equal(resolve(a, "old.pseudo", ["Api"])[0]?.uri, `${group}/api.pseudo`);
});
test("imports in comments or doc text are not declarations", () => {
  const a = analyze([source("main.axiom", 'doc "import { Api } from \'./api.axiom\'"\n// import { Api } from "./api.axiom"'), api]);
  assert.equal(a.documents[0].imports.length, 0);
  assert.deepEqual(resolve(a, "main.axiom", ["Api"]), []);
});
test("Ctrl+Space offers import filenames in the same workspace", () => {
  const {items}=suggestions('import { Api } from "./¦"',[api, source("private.axiom","project Private {}","file:///other")]);
  assert.deepEqual(items.map(i=>i.label), ["./api.axiom"]);
  assert.equal(items[0].kind,"file");
});
test("Ctrl+Space offers exported names, not already selected imports or nested members", () => {
  const {items}=suggestions('import { Api, ¦ } from "./api.axiom"',[api]);
  assert.ok(items.some(i=>i.label==='Mode'));
  assert.ok(!items.some(i=>['Api','save'].includes(i.label)));
});
test("uses completion preserves imported alias names and definition identity", () => {
  const {items}=suggestions('import { Api as Backend } from "./api.axiom"\nproject Web { uses ¦ }',[api]);
  assert.deepEqual(items.map(i=>i.label),['Backend']);
});
test("namespace member completion resolves the selected file", () => {
  const {items}=suggestions('import * as Backend from "./api.axiom"\ndoc "$Backend.Api.¦"',[api]);
  assert.deepEqual(items.map(i=>i.label),['save']);
});
test("imported finite values remain available to completion", () => {
  const {items}=suggestions('import { Mode as RunMode } from "./api.axiom"\nmode: RunMode = ¦',[api]);
  assert.deepEqual(items.map(i=>i.label),['fast','safe']);
});
test("unsaved target changes update imports, completion and diagnostics", () => {
  const first=suggestions('import { Api } from "./api.axiom"\nuses ¦',[api]);
  assert.ok(first.items.some(i=>i.label==='Api'));
  const second=suggestions('import { Api } from "./api.axiom"\nuses ¦',[source("api.axiom",'project Renamed {}')]);
  assert.equal(second.items.length,0);
  assert.ok(second.a.findings.get(second.model.source.uri)!.some(f=>f.code==='missing-import-name'));
});
test("highlighting classifies imported aliases, references and import keywords", () => {
  const a=analyze([source('main.axiom','import { Api as Backend } from "./api.axiom"\nuses Backend\ndoc "$Backend.save"'),api]);
  const m=a.documents[0],h=highlights(a,m);
  for(const word of ['import','from','as'])assert.ok(h.some(t=>m.source.text.slice(t.start,t.end)===word&&t.type==='keyword'));
  assert.ok(h.some(t=>m.source.text.slice(t.start,t.end)==='Backend'&&t.type==='namespace'));
  assert.ok(h.some(t=>m.source.text.slice(t.start,t.end)==='save'&&t.type==='function'));
});


test("a missing imported alias colliding with a local name never resolves as valid", () => {
  const a = analyze([source("main.axiom", 'import { Missing as Api } from "./api.axiom"\nproject Api {}\nuses Api'), api]);
  assert.equal(resolve(a,"main.axiom",["Api"]).length,0);
  assert.ok(findings(a,"main.axiom").some(f=>f.code==="ambiguous-import"));
});
test("the same name in a local container and an imported container stays distinguishable", () => {
  const {items}=suggestions('import { Api } from "./api.axiom"\nproject ApiClient { uses ¦ }',[api]);
  assert.ok(items.some(i=>i.label==='Api'));
});

test("file-first imports support named lists, aliases, namespaces and documents", () => {
  const guide = source("guide.md", "# A guide");
  const forms = [
    'from "./api.axiom" import Api as Backend, Mode',
    'from "./api.axiom" import {\n Api as Backend,\n Mode,\n}',
  ];
  for (const form of forms) {
    const a = analyze([source("main.axiom", form + '\nfrom "./api.axiom" import * as Remote\nfrom "./guide.md" import Guide\nuses Backend\ndoc Guide'), api, guide]);
    assert.equal(resolve(a, "main.axiom", ["Backend"])[0]?.name, "Api");
    assert.equal(resolve(a, "main.axiom", ["Remote","Api"])[0]?.uri, api.uri);
    assert.equal(a.resolve({ uri: source("main.axiom", "").uri, group, scope: [], path: ["Guide"], start: 0, end: 0, role: "doc" })[0]?.uri, guide.uri);
    assert.deepEqual(findings(a, "main.axiom"), []);
  }
  const { items } = suggestions('from "./api.axiom" import ¦', [api]);
  assert.ok(items.some(item => item.label === "Api"));
});

test("prefix groups lower to ordinary imports from exact child files", () => {
  const button = source("ui/button.axiom", "Button");
  const icon = source("ui/deep/icon.axiom", "Icon");
  const text = 'from "./ui/" import {\n    "button.axiom": { Button },\n    "deep/icon.axiom": { Icon as Glyph },\n}\nshape: Glyph\n';
  const a = analyze([source("main.axiom", text), button, icon, api]);
  assert.deepEqual(a.documents[0].imports.map(i => i.specifier), ["./ui/button.axiom", "./ui/deep/icon.axiom"]);
  assert.equal(resolve(a, "main.axiom", ["Button"])[0]?.uri, button.uri);
  assert.equal(resolve(a, "main.axiom", ["Glyph"])[0]?.uri, icon.uri);
  assert.deepEqual(findings(a, "main.axiom"), []);
  const names = suggestions(text.replace("{ Button }", "{ ¦ }"), [button, icon, api]).items;
  assert.ok(names.some(item => item.label === "Button"));
  const paths = suggestions(text.replace('"button.axiom"', '"button¦.axiom"'), [button, icon, api]).items;
  assert.deepEqual(paths.map(item => item.label).sort(), ["button.axiom", "deep/icon.axiom"]);
});

test("a bad group does not partially resolve and does not escape its prefix", () => {
  const button = source("ui/button.axiom", "Button");
  const text = 'from "./ui/" import { "button.axiom": { Button }, "../api.axiom": { Api } }\n';
  const a = analyze([source("main.axiom", text), button, api]);
  assert.equal(resolve(a, "main.axiom", ["Api"]).length, 0);
  assert.equal(resolve(a, "main.axiom", ["Button"]).length, 0);
  assert.ok(findings(a, "main.axiom").some(f => f.code === "open-import"));
  const b = analyze([source("main.axiom", "from: Text = 'here'\n")]);
  assert.ok(b.documents[0].declarations.some(d => d.name === "from"));
});

test("postfix groups share recursive paths, alias names and resolve leaves", () => {
  const a = analyze([
    source("main.axiom", 'import {\n Button, Label as Caption from "buttons.axiom"\n { Search from "search.axiom"; { Close from "close.axiom" } from "system/" } from "icons/"\n Guide from "guide.md"\n} from "./ui/"'),
    source("ui/buttons.axiom", "Button\nLabel"),
    source("ui/icons/search.axiom", "Search"),
    source("ui/icons/system/close.axiom", "Close"),
    source("ui/guide.md", "# Guide"),
  ]);
  const main = a.documents[0];
  assert.deepEqual(main.imports.map(i => [i.specifier, i.pathPrefix]), [
    ["./ui/buttons.axiom", "./ui/"],
    ["./ui/icons/search.axiom", "./ui/icons/"],
    ["./ui/icons/system/close.axiom", "./ui/icons/system/"],
    ["./ui/guide.md", "./ui/"],
  ]);
  assert.equal(resolve(a, "main.axiom", ["Caption"])[0]?.name, "Label");
  assert.equal(resolve(a, "main.axiom", ["Close"])[0]?.uri, source("ui/icons/system/close.axiom", "").uri);
  assert.deepEqual(resolve(a, "main.axiom", ["icons", "Search"]), []);
  assert.deepEqual(findings(a, "main.axiom"), []);
});

test("invalid postfix paths and excessive nesting leave the whole group open", () => {
  for (const row of [
    'Api from "../api.axiom"',
    'Api from "/api.axiom"',
    '{ Api from "api.axiom" } from "../"',
    '{ Api from "api.axiom" } from "icons.axiom"',
    'Api from "https://example.test/api.axiom"',
    '{ '.repeat(32) + 'Api from "api.axiom"' + ' } from "sub/"'.repeat(32),
  ]) {
    const a = analyze([source("main.axiom", 'import {\n Button from "button.axiom"\n ' + row + '\n} from "./ui/"'), source("ui/button.axiom", "Button"), api]);
    assert.equal(resolve(a, "main.axiom", ["Button"]).length, 0, row);
    assert.ok(findings(a, "main.axiom").some(f => f.code === "open-import"), row);
  }
});
