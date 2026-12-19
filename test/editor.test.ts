import { strict as assert } from "node:assert";
import { test } from "node:test";
import { analyzeDocuments, parse, type Source } from "../src/core";
import { complete, highlights } from "../src/editor";

function fixture(marked: string, others: Source[] = []) {
  const offset = marked.indexOf("¦");
  const model = parse({ uri: "file:///workspace/main.pseudo", text: marked.replace("¦", ""), group: "root" });
  const analysis = analyzeDocuments([model, ...others.map(parse)]);
  return { model, analysis, offset, items: complete(analysis, model, offset) };
}
const external = (text: string, group = "root"): Source => ({ uri: "file:///workspace/api.pseudo", text, group });
const labels = (f: ReturnType<typeof fixture>) => f.items.map(i => i.label);

test("uses suggests known architecture elements across files, not arbitrary words or itself", () => {
  const f = fixture('project Web {\n uses ¦\n}\nDraft\nmode = 3', [external("project Api {}\nservice Database {}")]);
  assert.deepEqual(labels(f), ["Api", "Database"]);
  assert.ok(f.items.every(i => i.kind === "namespace"));
});
test("partial unclosed blocks retain their lexical scope", () => {
  const f = fixture("project Outer {\n component Local {}\n project Web { uses ¦", [external("project Api {}")]);
  assert.ok(labels(f).includes("Local"));
  assert.ok(labels(f).includes("Api"));
  assert.ok(!labels(f).includes("Web"));
});
test("completion does not leak sibling members or another workspace root", () => {
  const f = fixture("project Other { component Hidden {} }\nproject Web { uses ¦ }", [external("project Foreign {}", "different")]);
  assert.deepEqual(labels(f), ["Other"]);
});
test("qualified completion returns only members of the resolved parent", () => {
  const f = fixture("project Api {\n save: Text → Text ! ∅\n timeout = 30\n}\nvalue = Api.¦");
  assert.deepEqual(labels(f), ["save", "timeout"]);
});
test("an inner namespace shadows outer members, even for incomplete paths", () => {
  const f = fixture("project Api { old = 1 }\nproject Web {\n project Api { fresh = 2 }\n value = Api.¦\n}");
  assert.deepEqual(labels(f), ["fresh"]);
});
test("ambiguous parents do not produce invented member resolution", () => {
  assert.deepEqual(labels(fixture("project Api { a = 1 }\nproject Api { b = 2 }\nx = Api.¦")), []);
});
test("an ambiguous visible name is explicitly labelled", () => {
  const f = fixture("uses ¦", [external("project Api {}\nproject Api {}")]);
  assert.equal(f.items.find(i => i.label === "Api")?.detail, "Ambiguous: 2 definitions");
});
test("partial word replacement preserves the qualifier and does not duplicate the suffix", () => {
  const f = fixture("project Api { timeout = 30 }\nx = Api.ti¦meout");
  const item = f.items.find(i => i.label === "timeout")!;
  assert.equal(f.model.source.text.slice(item.start, item.end), "timeout");
  assert.ok(f.model.source.text.slice(0, item.start).endsWith("Api."));
});
test("bare dollar and qualified doc references complete", () => {
  assert.deepEqual(labels(fixture('doc "See $¦."', [external("project Api {}") ])), ["Api"]);
  assert.deepEqual(labels(fixture('doc "See $Api.¦."', [external("project Api { value = 1 }")])), ["value"]);
});
for (const text of [
  'doc "Api is plain prose ¦."',
  'value = "$¦"',
  '// uses ¦',
  '/* uses ¦ */',
  'doc "Escaped \\$¦"',
  'doc "Example `$¦`"',
  'doc """\n```text\n$¦\n```\n"""',
  'doc """<span title="$¦">Text</span>"""',
  'doc "[link](path/$¦)"',
  'doc "$$¦$$"'
]) test(`no source completion inside literal context: ${text}`, () => {
  assert.deepEqual(labels(fixture(text, [external("project Api {}") ])), []);
});
test("doc refs work in emphasis and after Unicode text", () => {
  assert.deepEqual(labels(fixture('doc "Über **$¦**"', [external("project Api {}") ])), ["Api"]);
});
test("type and effect contexts offer the corresponding contracts", () => {
  const source = external("Draft\neffect Storage\nResult = {ok, error}\nproject Api {}\nport = 30");
  const types = labels(fixture("f: ¦", [source]));
  assert.ok(types.includes("Draft") && types.includes("Result") && types.includes("Text"));
  assert.ok(!types.includes("port"));
  assert.deepEqual(labels(fixture("f: Draft → Result ! {¦}", [source])), ["Storage"]);
});
test("allowed values use existing finite union/intersection/difference analysis", () => {
  const f = fixture("A = {fast, safe, stale}\nMode = A \\ {stale}\nmode: Mode = ¦");
  assert.deepEqual(labels(f), ["fast", "safe"]);
});
test("empty finite sets do not invent values", () => {
  assert.deepEqual(labels(fixture("mode: {fast} ∩ {safe} = ¦")), []);
});
test("function parameters are local completion candidates", () => {
  const f = fixture("f: Text → Text ! ∅\nf(input) = {\n return ¦\n}");
  assert.ok(labels(f).includes("input"));
  assert.equal(f.items.find(i => i.label === "input")?.kind, "parameter");
  assert.ok(!labels(fixture("f: Text → Text ! ∅\nf(input) = { }\nx = ¦")).includes("input"));
});
test("declaration names are free text, not references to existing declarations", () => {
  assert.deepEqual(labels(fixture("project ¦", [external("project Api {}") ])), []);
});
test("semantic roles distinguish aliases, states, properties, type uses and functions", () => {
  const f = fixture("Draft\neffect Storage\nResult = {saved, unavailable}\nproject Api {\n timeout: ℕ = 30\n save: Draft → Result ! {Storage}\n save(draft) = { return draft }\n}\nuses Api\ndoc \"$Api\"¦");
  const ts = highlights(f.analysis, f.model).map(t => ({ ...t, text: f.model.source.text.slice(t.start, t.end) }));
  assert.ok(ts.some(t => t.text === "Result" && t.type === "enum" && t.modifiers.includes("declaration")));
  assert.ok(ts.some(t => t.text === "saved" && t.type === "enumMember"));
  assert.ok(ts.some(t => t.text === "timeout" && t.type === "property"));
  assert.ok(ts.some(t => t.text === "ℕ" && t.type === "type"));
  assert.equal(ts.filter(t => t.text === "save" && t.type === "function").length, 2);
  assert.equal(ts.filter(t => t.text === "Draft" && t.type === "type").length, 2);
  assert.equal(ts.filter(t => t.text === "draft" && t.type === "parameter").length, 2);
  assert.equal(ts.filter(t => t.text === "Storage" && t.type === "type").length, 2);
  assert.ok(ts.some(t => t.text === "Api" && t.type === "namespace" && t.modifiers.includes("documentation")));
  assert.ok(ts.some(t => t.text === "project" && t.type === "keyword"));
  for (let i = 1; i < ts.length; i++) assert.ok(ts[i].start >= ts[i - 1].end, "semantic spans never overlap");
});
test("semantic highlighting does not turn ordinary documentation into code", () => {
  const f = fixture('Draft\ndoc "Draft is a word; `$Draft` is code; $Draft is a link."¦');
  const ts = highlights(f.analysis, f.model).filter(t => f.model.source.text.slice(t.start,t.end) === "Draft");
  assert.equal(ts.length, 2);
});
test("semantic references and completion reflect the latest workspace model", () => {
  const first = fixture("uses ¦Api", [external("project Api {}")]);
  const second = fixture("uses ¦Api", [external("project Backend {}")]);
  assert.deepEqual(labels(first), ["Api"]);
  assert.deepEqual(labels(second), ["Backend"]);
  assert.ok(!highlights(second.analysis, second.model).some(t => second.model.source.text.slice(t.start,t.end) === "Api"));
});
test("messages are English while source and informational severity remain unchanged", () => {
  const text = 'project Web { uses Missing }\nport: {1, 2} = 3\nfn: Text → Text\n';
  const model = parse({ uri: 'test', text });
  const found = analyzeDocuments([model]).findings.get('test')!;
  assert.ok(found.some(f => f.message === 'Missing reference: Missing' && f.severity === 'information'));
  assert.ok(found.some(f => f.message === 'Value does not belong to the declared set for port.' && f.severity === 'error'));
  assert.ok(found.some(f => f.message.startsWith('Effect annotation is still open;')));
  assert.equal(model.source.text, text);
});

test("draft files have no parser-based completion or semantic highlighting", () => {
  const f = fixture("@draft\nproject Api {}\nuses ¦", [external("project Backend {}")]);
  assert.equal(f.model.draft, true);
  assert.deepEqual(f.items, []);
  assert.deepEqual(highlights(f.analysis, f.model), []);
});


test("builtin completion uses keyboard-typable names while Unicode source remains readable", () => {
  const names = labels(fixture("port: ¦"));
  assert.ok(names.includes("Natural"));
  assert.ok(names.includes("Integer"));
  assert.ok(names.every(name => /^[\x00-\x7f]+$/.test(name)));
});
