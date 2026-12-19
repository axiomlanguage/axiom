import { strict as assert } from "node:assert";
import { test } from "node:test";
import { readFileSync } from "node:fs";
import { analyze, parse, parseSourceStrict } from "../src/core";
import { docReferences, tokenize } from "../src/syntax";
import { inspectProjectConfiguration } from "../src/projectConfiguration";
import { importUri, relativeFilePath } from "../src/imports";

const run = (text: string) => analyze([{ uri: "file:///a.pseudo", text }]);
const findings = (text: string) => [...run(text).findings.values()].flat();
const errors = (text: string) => findings(text).filter(f => f.severity === "error");
const missing = (text: string) => findings(text).filter(f => f.code === "missing-reference");

test("an empty or partial document requires no wrapper", () => {
  assert.deepEqual(findings(""), []);
  assert.deepEqual(errors("project Web { uses Api"), []);
  assert.equal(missing("project Web { uses Api").length, 1);
});
test("unresolved references are information, never errors", () => {
  const result = missing('project Web { uses Api; doc "$Api" }');
  assert.equal(result.length, 2);
  assert.ok(result.every(f => f.severity === "information"));
});
test("ordinary prose is not searched for names", () => {
  assert.deepEqual(findings('doc "Api, Project, unknown. Eine normale Beschreibung."'), []);
});
test("references resolve in scope and across files", () => {
  const a = analyze([
    { uri: "file:///web.pseudo", text: 'project Web { uses Api; doc "$Api.save" }' },
    { uri: "file:///api.pseudo", text: 'project Api { save: Text → Text ! ∅ }' }
  ]);
  assert.deepEqual([...a.findings.values()].flat(), []);
  const ref = a.documents[0].references.at(-1)!;
  assert.equal(a.resolve(ref)[0].path.join("."), "Api.save");
});
test("unrelated workspace roots never resolve each other's names", () => {
  const a = analyze([
    { uri: "file:///a.pseudo", group: "one", text: "project Api {}" },
    { uri: "file:///b.pseudo", group: "two", text: "uses Api" }
  ]);
  assert.equal(a.findings.get("file:///b.pseudo")![0].code, "missing-reference");
});
test("nested names do not leak into another project", () => {
  assert.equal(missing('project A { type Inner }\nproject B { doc "$Inner" }').length, 1);
});
test("qualified missing members remain unresolved", () => {
  assert.equal(missing('project Api {}\ndoc "$Api.save"').length, 1);
});
test("a nearer namespace shadows a global one", () => {
  const text = 'project Api { type Value }\nproject Web { project Api {}\n doc "$Api.Value" }';
  assert.equal(missing(text).length, 1);
});
test("comments and ordinary strings cannot create fake declarations", () => {
  const text = '// project Api {}\nx = "project Api {}"\n/* project Api {} */\nuses Api';
  assert.equal(missing(text).length, 1);
  assert.equal(parse({uri:"a",text}).declarations.length, 1);
});
test("brackets in comments and doc blocks are ignored", () => {
  assert.deepEqual(errors('doc """# heading\n{ missing close\n<script>}</script>\n"""\n// ]\nproject A {}'), []);
});
test("unclosed strings and brackets are open drafting information", () => {
  assert.equal(findings('doc """draft')[0].code, "open-string");
  assert.equal(findings('project A {')[0].code, "open-bracket");
  assert.deepEqual(errors('project A {'), []);
});
test("a mismatched closing bracket is a structural contradiction", () => {
  assert.equal(errors('project A { ] }')[0].code, "unexpected-close");
});
test("@draft on the first line keeps future syntax entirely outside analysis", () => {
  const body = 'project Api { ]\nimport { Other } from "./missing.axiom"\nuses Missing\n';
  for (const marker of ["@draft", "@draft \t", "\uFEFF@draft"]) {
    for (const newline of ["\n", "\r\n"]) {
      const text = marker + newline + body;
      const model = parse({ uri: "file:///draft.axiom", text });
      assert.equal(model.draft, true);
      assert.equal(model.source.text, text);
      assert.deepEqual([model.tokens, model.declarations, model.references, model.imports, model.findings], [[], [], [], [], []]);
      assert.deepEqual(analyze([{ uri: "file:///draft.axiom", text }]).findings.get("file:///draft.axiom"), []);
    }
  }
});
test("@draft must be the entire first line, and removing it restores checks", () => {
  const invalid = 'project Api { ] }';
  for (const prefix of ["", "\n@draft\n", "// @draft\n", 'doc "@draft"\n', "@drafted\n", " @draft\n", "@draft // note\n"]) {
    const text = prefix + invalid;
    assert.equal(parse({ uri: "file:///draft.axiom", text }).draft, undefined);
    assert.ok(analyze([{ uri: "file:///draft.axiom", text }]).findings.get("file:///draft.axiom")!.some(f => f.code === "unexpected-close"));
  }
  assert.equal(parse({ uri: "file:///draft.axiom", text: "@draft" }).draft, true);
});
test("a signature and its body are not duplicate declarations", () => {
  assert.deepEqual(findings('f: Text → Text ! ∅\nf(value) = { doc "$value"\n return value }'), []);
});
test("an omitted effect annotation is an open contract", () => {
  const fs = findings('f: Text → Text');
  assert.equal(fs.length, 1);
  assert.equal(fs[0].code, "missing-effects");
  assert.equal(fs[0].severity, "information");
});
test("effect references are checked separately from outcome states", () => {
  assert.deepEqual(findings('effect Storage\nf: Text → {saved, unavailable} ! {Storage}'), []);
  assert.equal(missing('f: Text → {saved, unavailable} ! {Storage}').length, 1);
});
test("configuration literals must satisfy explicit finite constraints", () => {
  assert.deepEqual(findings('config Runtime { retry: {0, 1, 2} = 2 }'), []);
  assert.equal(errors('config Runtime { retry: {0, 1, 2} = 7 }')[0].code, "invalid-value");
});
test("named finite sets and unions, intersections and differences work", () => {
  const defs = 'A = {1, 2}\nB = {2, 3}\nC = (A ∪ B) \\ {3}\n';
  assert.deepEqual(findings(defs + 'value: C = 2'), []);
  assert.equal(errors(defs + 'value: C = 3')[0].code, "invalid-value");
  assert.deepEqual(findings('A = {1, 2} ∩ {2, 3}\nx: A = 2'), []);
  assert.deepEqual(findings('A = {1} | {2}\nx: A = 2'), []);
});
test("finite state literals are not undefined names", () => {
  assert.deepEqual(findings('Mode = {fast, safe}\nmode: Mode = safe'), []);
});
test("an unknown value reference must not be declared contradictory", () => {
  const fs = findings('Mode = {fast, safe}\nmode: Mode = selectedMode');
  assert.equal(fs.filter(f => f.severity === "error").length, 0);
  assert.equal(fs.filter(f => f.code === "missing-reference").length, 1);
});
test("unknown constraints do not create false value errors", () => {
  assert.deepEqual(errors('port: UndescribedRange = 70000'), []);
  assert.equal(missing('port: UndescribedRange = 70000').length, 1);
});
test("basic mathematical and scalar domains are checked", () => {
  assert.deepEqual(errors('n: ℕ = 0\nz: ℤ = -3\ns: Text = "hello"\nb: Bool = true'), []);
  assert.equal(errors('n: ℕ = -1\nz: ℤ = 1.5\ns: Text = 42\nb: Bool = 0').length, 4);
});
test("number comparison does not round large integers", () => {
  assert.equal(errors('x: {9007199254740992} = 9007199254740993').length, 1);
  assert.deepEqual(findings('x: {30} = 3e1\ny: {0} = -0\nz: {1.5} = 1.500'), []);
});
test("conflicting literal assignments are errors", () => {
  const fs = findings('timeout = 30\ntimeout = 45');
  assert.equal(fs.filter(f => f.code === "conflicting-value").length, 2);
  assert.ok(fs.every(f => f.severity === "error"));
});
test("repeated partial declarations stay ambiguous rather than invented", () => {
  const fs = findings('project Api {}\nproject Api {}\nuses Api');
  assert.ok(fs.every(f => f.severity === "information"));
  assert.ok(fs.some(f => f.code === "ambiguous-reference"));
});
test("verification marks unknown expressions unverified while legacy editor remains permissive", () => {
  const text = 'fancy expression about a system\nreturn something |> whatever';
  assert.deepEqual(findings(text), []);
  const strict = parseSourceStrict({ uri: "file:///unknown.axiom", text });
  assert.ok(strict.findings.some(f => f.code === "unverified-syntax"));
});
test("aliases that are not evaluated do not produce value contradictions", () => {
  assert.deepEqual(errors('A = 3\nB = 3\nx = A\nx = B'), []);
  assert.deepEqual(errors('A = B\nB = A\nx: A = 3'), []);
});
test("doc refs respect escape, inline code, code fences, attributes and URLs", () => {
  const doc = [
    '$Api and $Api.save.', '\\$Escaped `$Inline`',
    '```text', '$Fenced', '```', '$After',
    '<a href="$Attribute">$Visible</a>',
    '<code>$Code</code><!-- $Comment -->',
    '[label](https://example.com/$Url)', '$$x$$'
  ].join('\n');
  assert.deepEqual(docReferences(doc, 0).map(r => r.path.join('.')), ['Api','Api.save','After','Visible']);
});
test("qualified doc ref ranges exclude the dollar and final punctuation", () => {
  const text = 'doc "😀 Referenz: $Api.save."';
  const ref = parse({uri:'a',text}).references[0];
  assert.equal(text.slice(ref.start, ref.end), 'Api.save');
  assert.equal(ref.start, text.indexOf('Api'));
});
test("doc refs work inside otherwise unsupported expressions", () => {
  const text = 'f: Text → Text ! ∅\nf(x) = { return match x { doc "$Missing" } }';
  assert.equal(missing(text).length, 1);
});
test("the included example has only intentional missing/open information", () => {
  const text = readFileSync('test/fixtures/doc-html.axiom', 'utf8');
  assert.deepEqual(errors(text), []);
  assert.deepEqual(missing(text).map(f => f.message), ['Missing reference: Search']);
});
test("UTF-16 token ranges and CRLF preserve source locations", () => {
  const text = 'doc "😀"\r\nproject Äpi {}\r\nuses Äpi';
  for (const t of tokenize(text).tokens) assert.equal(text.slice(t.start,t.end), t.text);
  assert.deepEqual(findings(text), []);
});
test("bounded random drafting text never throws", () => {
  let seed = 17;
  const chunks = ['project A {','doc "','}',']','(', 'uses Api','\n',';', '"""', '\\', 'x = 2', '/*','*/', '//'];
  for (let n = 0; n < 200; n++) {
    let text = '';
    for (let j = 0; j < 20; j++) { seed = (seed * 1664525 + 1013904223) >>> 0; text += chunks[seed % chunks.length]; }
    assert.doesNotThrow(() => run(text));
  }
});

test("deeply nested drafts stop at an informational analysis boundary", () => {
  const text = "project A {".repeat(150);
  const fs = findings(text);
  assert.ok(fs.some(f => f.code === "analysis-limit"));
  assert.ok(fs.every(f => f.severity === "information"));
});

test("Rust bridge preserves astral identifier, doc reference and diagnostic UTF-16 spans", () => {
  const text = 'namespace 𐐀 {\r\n type 𐐁\r\n doc "😀 $𐐁 and $Missing"\r\n}\r\nuses 𐐀.𐐁\r\n]';
  const lexed = tokenize(text);
  for (const token of lexed.tokens) {
    assert.equal(text.slice(token.start, token.end), token.text);
    if (token.kind === 'string') {
      assert.equal(text.slice(token.contentStart, token.contentEnd), '😀 $𐐁 and $Missing');
    }
  }
  const analysis = run(text);
  const model = analysis.documents[0];
  assert.deepEqual(model.declarations.map(d => [d.name, d.start, d.end]), [
    ['𐐀', text.indexOf('𐐀'), text.indexOf('𐐀') + 2],
    ['𐐁', text.indexOf('𐐁'), text.indexOf('𐐁') + 2]
  ]);
  const doc = model.references.find(r => r.role === 'doc' && r.path[0] === '𐐁')!;
  assert.equal(doc.start, text.indexOf('$𐐁') + 1);
  assert.equal(doc.end, doc.start + 2);
  assert.equal(analysis.resolve(doc)[0].name, '𐐁');
  const qualified = model.references.find(r => r.path.length === 2)!;
  assert.equal(text.slice(qualified.start, qualified.end), '𐐀.𐐁');
  assert.equal(analysis.resolve(qualified)[0].name, '𐐁');
  const fs = [...analysis.findings.values()].flat();
  const missing = fs.find(f => f.code === 'missing-reference')!;
  assert.equal(text.slice(missing.start, missing.end), 'Missing');
  const close = fs.find(f => f.code === 'unexpected-close')!;
  assert.equal(close.start, text.length - 1);
  assert.equal(close.end, text.length);
  assert.deepEqual(docReferences('😀 $𐐀.𐐁.', 7), [{ path: ['𐐀', '𐐁'], start: 11, end: 16 }]);
});

test("doc fence whitespace keeps existing BOM, NEL and line-separator semantics", () => {
  const names = (text: string) => docReferences(text, 0).map(r => r.path.join('.'));
  assert.deepEqual(names('~~~\uFEFF\n$Hidden\n~~~\uFEFF\n$Visible'), ['Visible']);
  assert.deepEqual(names('~~~\u0085\n$Hidden\n~~~\u0085\n$StillHidden'), []);
  for (const separator of ['\r', '\u2028', '\u2029']) {
    assert.deepEqual(names(`~~~${separator}\n$First\n~~~${separator}\n$Second`), ['First', 'Second']);
  }
});

test("editor transport preserves lone UTF-16 units and genuine private-use scalars without collisions", () => {
  const reserved = [0xF0000, 0xF0001, 0xF07FF, 0xF0800].map(c => String.fromCodePoint(c));
  const texts = ['\uD800', '\uDC00', '\uDFFF', '😀\uD800x\uDC00', ...reserved,
    `doc "\uD800 ${reserved.join('')} $Missing"\r\n]`];
  for (const text of texts) {
    const model = parse({ uri: 'file:///draft.axiom', text });
    assert.equal(model.source.text, text);
    for (const token of model.tokens) assert.equal(text.slice(token.start, token.end), token.text);
    for (const ref of model.references) assert.equal(text.slice(ref.start, ref.end), ref.path.join('.'));
  }
  assert.deepEqual(tokenize('\uD800').tokens.map(t => [t.kind, t.text, t.start, t.end]), [['symbol', '\uD800', 0, 1]]);
  for (const text of reserved) assert.deepEqual(tokenize(text).tokens.map(t => [t.kind, t.text, t.start, t.end]), [['symbol', text, 0, 2]]);
  assert.deepEqual(errors('x: {"\\ud800"} = "\uD800"'), []);
  assert.deepEqual(errors('x: {"\\udb80\\udc00"} = "\u{F0000}"'), []);
  assert.equal(errors('x: {"\uD800"} = "\u{F0000}"')[0].code, 'invalid-value');
  const text = `doc "\uD800 ${reserved.join('')} $Missing"\n]`;
  const result = findings(text);
  assert.equal(result.find(f => f.code === 'missing-reference')!.start, text.indexOf('Missing'));
  assert.equal(result.find(f => f.code === 'unexpected-close')!.start, text.length - 1);
  const units = Array.from({ length: 2048 }, (_, i) => String.fromCharCode(0xD800 + i)).join(' ');
  assert.equal(parse({ uri: 'file:///units.axiom', text: units }).source.text, units);
});


test("configuration and filename transport preserve lone units and original private-use values", () => {
  for (const value of ['\uD800', '\uDC00', '\u{F0000}', '\u{F0800}', '\uD800\u{F0000}']) {
    for (const literal of [`"${value}"`, JSON.stringify(value)]) {
      const text = `project App { config settings { label: Text = ${literal} } }`;
      const analysis = analyze([{ uri: 'file:///app.axiom', text }]);
      const snapshot = inspectProjectConfiguration(analysis, 'file:///app.axiom');
      const configuration = snapshot.projects[0].configuration[0].value;
      assert.equal(configuration.kind, 'object');
      if (configuration.kind === 'object') assert.deepEqual(configuration.entries[0].value, { kind: 'literal', value });
    }
  }
  for (const value of ['\u{F0000}', '\u{F0800}']) {
    const model = parse({ uri: 'file:///a.axiom', text: `import { X } from "./${value}.axiom"` });
    const target = `file:///${encodeURIComponent(value)}.axiom`;
    assert.equal(importUri(model, model.imports[0]), target);
    assert.equal(relativeFilePath('file:///a.axiom', target), `./${value}.axiom`);
  }
});
