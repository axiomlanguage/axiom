// Run after npm run build. Compare user-visible import and reference
// diagnostics from the real clients with the native workspace reader.
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, realpathSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { createAxiom } from './wasm-host.mjs';
import { analyze } from '../out/src/core.js';
import { diagnose } from '../out/web/readers.js';
import { checkAll, loadCore, sourceImports } from '../out/web/core.js';

const [compiler, cli, scratch, trace] = process.argv.slice(2);
assert(compiler && cli && scratch && trace, 'usage: node compiler/test-import-parity.mjs COMPILER AXIOM SCRATCH REPORT');
const base = realpathSync(mkdtempSync(join(scratch, 'axiom-import-clients.')));
const binary = resolve(compiler);
const command = resolve(cli);
const group = pathToFileURL(base).href;
const wasm = readFileSync(new URL('../out/web/axiom_core.wasm', import.meta.url));
const original = globalThis.fetch;
globalThis.fetch = async () => new Response(wasm, { headers: { 'content-type': 'application/wasm' } });
try {
    await loadCore('axiom_core.wasm');
} finally {
    globalThis.fetch = original;
}

mkdirSync(join(base, 'present'));
const files = {
    'grades.ax': 'Grade = {c}\nf: Grade -> Number ! {}\n',
    'types.ax': 'project Api { save: Text -> Text ! {} }\n',
    'draft.ax': '@draft\nfuture [\n',
    'guide.md': '# Guide\n',
    'forward.ax': 'import { Api } from "./types.ax"\n',
    'dupes.ax': 'Repeated\nRepeated\nproject Group { Single; Same; Same }\n',
    'single.ax': 'Repeated\nproject Group { Same }\n',
    '☀ catalog.ax': '// 🐝\nnamespace Names { École; 𐐀Title }\n',
};
// «…» marks a use or connection. ‹…› marks a documentation reference.
// Strip the markers before any client reads the input. They specify
// exact UTF-16 spans independently of either implementation's parser.
const cases = [
    ['import { Api as Backend } from "./types.ax"\nuses «Backend»', []],
    ['from "./types.ax" import Api\nuses «Api»', []],
    ['import * as Backend from "./types.ax"\nuses «Backend.Api»', []],
    ['import { Lost as Alias } from "./types.ax"', ['missing-import-name']],
    ['import { A, B } from "./gone.ax"', ['missing-import']],
    ['import { Api } from "./forward.ax"', ['missing-import-name']],
    ['import { Api } from "./draft.ax"\nuses «Api»', ['unvalidated-import', 'unvalidated-reference']],
    ['import * as Future from "./draft.ax"\nuses «Future.Api»', ['unvalidated-import', 'unvalidated-reference']],
    ['import { Mode } from "./draft.ax"\nmode: Mode = safe',
     ['unvalidated-import', 'unvalidated-reference', 'unvalidated-value']],
    ['import { Mode } from "./draft.ax"\nmode: Mode = "unknown"',
     ['unvalidated-import', 'unvalidated-reference']],
    ['import { Api } from "./draft.ax"\nproject Inner { Api; uses «Api» }', ['unvalidated-import']],
    ['import { Api } from "./draft.ax"\nproject Api {}\nuses «Api»',
     ['unvalidated-import', 'ambiguous-import', 'unvalidated-reference']],
    ['import { Lost as Alias } from "./types.ax"\nimport { Api as Alias } from "./gone.ax"',
     ['missing-import-name', 'ambiguous-import', 'missing-import', 'ambiguous-import']],
    ['import Guide from "./guide.md"', []],
    ['import { Guide } from "./guide.md"', ['document-import-form']],
    ['import * as Whole from "./guide.md"', ['document-import-form']],
    ['import Whole from "./types.ax"', ['document-import-form']],
    ['import { Api } from "package"', ['unsupported-import']],
    ['import { Api } from "./notes.txt"', ['unsupported-import']],
    ['import { Api as } from "package"', ['open-import']],
    ['import {} from "./gone.ax"', ['missing-import']],
    ['import {} from "./types.ax"', []],
    ['import {} from "./guide.md"', ['document-import-form']],
    ['project Example { import { Api } from "./types.ax" }', ['import-scope']],
    ['import { Api }', ['open-import']],
    ['Repeated\nRepeated\nuses «Repeated»', ['ambiguous-reference']],
    ['uses «Gone»', ['missing-reference']],
    ['uses\u00a0«Unknown»', ['missing-reference']],
    ['uses «First\u2003.\u2003Field»', ['missing-reference']],
    ['uses\u3000🐝', []],
    ['uses\uFEFF«Missing»', ['missing-reference']],
    ['uses «Ab»\u0085«Cd»', ['missing-reference', 'missing-reference']],
    ['uses Integer\nuses Text\nuses true\nuses false\nuses null', []],
    ['connect «Foo.Bar» -> «Other»', ['missing-reference', 'missing-reference']],
    ['import { Names as UI } from "./☀ catalog.ax"\nconnect «UI.𐐀Title» -> «UI.École»\ndoc "$‹UI.𐐀Title›"', []],
    ['import { Terminal as Console } from "axiom:effects"\nuses «Console»', []],
    ['uses «First» + «Second»', ['missing-reference', 'missing-reference']],
    // The expected input set is looked up at the declaration, even for
    // an alias. An unresolved owner never supplies a literal.
    ['Grade = {a, "c"}\nVerdict = {pass, fail}\nclassify: Grade -> Verdict ! {}\nok: Verdict = classify(c)', []],
    ['Grade = {a, c}\nVerdict = {pass, fail}\nclassify: Grade -> Verdict ! {}\nx: Verdict = classify(pass)', ['missing-reference']],
    ['Grade = {c}\nf: Grade -> Number ! {}\nx = f(c + 1)', ['missing-reference']],
    ['Grade = {c}\nColor = {blue}\nf: (Grade, Color) -> Grade ! {}\nx = f(c, blue)', []],
    ['Grade = {c}\nColor = {blue}\nf: (Grade, Color) -> Grade ! {}\nx = f(blue, c)', ['missing-reference', 'missing-reference']],
    ['Grade = {c}\nf: (Grade, Grade) -> Number ! {}\nx = f(c)', ['missing-reference']],
    ['Grade = {c}\nf: Grade -> Number ! {}\nx = f(c, c)', ['missing-reference', 'missing-reference']],
    ['Grade = {c}\nf: Grade -> Number ! {}\nf: Grade -> Number ! {}\nx = f(c)', ['ambiguous-reference', 'missing-reference']],
    ['Grade = {c}\nx = unknown(c)', ['missing-reference', 'missing-reference']],
    ['import { f as choose } from "./grades.ax"\nGrade = {wrong}\nx = choose(c)\ny = choose(wrong)', ['missing-reference']],
    ['import * as Book from "./grades.ax"\nx = Book.f(c)\ny = Book.f(d)', ['missing-reference']],
    ['Grade = {c}\nf: Grade -> Number ! {}\nknown: Number = 3\nx = f(known)', []],
    ['Grade = {c}\nf: Grade -> Number ! {}\nimport { c } from "./draft.ax"\nx = f(c)', ['unvalidated-import', 'unvalidated-reference']],
    ['import { Button, Flag } from "axiom:ui"\nwindow: Flag = on\nButton Close { press { window = off } }', []],
    ['import { Button, Flag } from "axiom:ui"\nwindow: Flag = on\nButton Close { press { window = typo } }', ['missing-reference']],
    ['Flag = {on, off}\nwindow: Flag = on\nScreen { press { window = off } }', ['missing-reference']],
    ['Flag = {on, off}\nwindow: Flag = on\nControl { press: Text }\nControl Test { press { window = off } }', ['missing-reference']],
    ['import { Button } from "axiom:ui"\nButton Close { press { window = off } }', ['missing-reference']],
    ['import { Button, Flag } from "axiom:ui"\nwindow: Flag = on\nwindow: Flag = on\nButton Close { press { window = off } }', ['missing-reference']],
    ['x = find("abc", regex"b")', []],
    ['Grade = {c}\nfind: Grade -> Number ! {}\nx = find(missing)', ['missing-reference']],
    ['x = find(unknown, regex"b")', ['missing-reference', 'missing-reference']],
    // One scanner supplies Markdown text to the editor and native resolver.
    ['doc ‹Gone.Field›', ['missing-reference']],
    ['doc "🐝 $‹Gone.Æ.𐐀²_٠›." doc "$‹第二›"', ['missing-reference', 'missing-reference']],
    ['doc markdown"See $‹Visible.ℕ› and $Text"', ['missing-reference']],
    ['doc """\n  ~~~ax\n$Hidden\n   ~~~~\n$‹Shown›\n"""', ['missing-reference']],
    ['doc """\n```\n$Hidden\n"""', []],
    ['doc "`$X` ``$Y`` ` $‹Z›"', ['missing-reference']],
    ['doc "[$‹Name›](($url)) \\$escaped $math$ $$ $Display $$"', ['missing-reference']],
    ['doc "<!--$Comment--><PrE>$X</pre><code>$Y</CODE><script>$Z</script><style>$W</style>"', []],
    ['doc "<a title=\'> $Title\'>$‹Body›</a>"', ['missing-reference']],
    ['import Guide from "./guide.md"\ndoc ‹Guide›\ndoc "$‹Guide›"', []],
    ['import Guide from "./guide.md"\ndoc "$‹Guide.Field›"\nuses «Guide»', ['missing-reference', 'missing-reference']],
    ['import { Api as A } from "./types.ax"\ndoc "$‹A.save› $‹A.lost›"', ['missing-reference']],
    ['import * as D from "./types.ax"\ndoc ‹D.Api.save›', []],
    ['import { Api } from "./draft.ax"\ndoc "$‹Api›"', ['unvalidated-import', 'unvalidated-reference']],
    ['project Local { A; A; doc "$‹A›" }', ['ambiguous-reference']],
    ['project Local { doc "$‹A.b›"; project A { b } }', []],
    ['doc "$Text $Number $ℕ $Bool $‹Text.b›"', ['missing-reference']],
    ['doc "$‹One›"\ntext: Text = "$NotADoc"\ndoc "$‹Two›"', ['missing-reference', 'missing-reference']],
    // A namespace itself resolves. Only the file's own declarations are visible.
    ['import * as Backend from "./types.ax"\nuses «Backend»', []],
    ['import { Api as Backend } from "./types.ax"\nuses «Backend.save»', []],
    ['import * as Backend from "./types.ax"\nuses «Backend.Api.save»', []],
    ['import * as D from "./forward.ax"\nuses «D.Api»', ['missing-reference']],
    ['import { Api as One, Api as Two } from "./types.ax"\nuses «One.save»\nuses «Two.save»', []],
    // Count matches at the final component. A duplicate parent supplies no children.
    ['project Group { Item; Item }\nuses «Group.Item»', ['ambiguous-reference']],
    ['project Group { Known }\nproject Group { Other }\nuses «Group.Known»', ['missing-reference']],
    ['import { Repeated } from "./dupes.ax"\nuses «Repeated»', ['ambiguous-reference']],
    ['import { Repeated as Item } from "./dupes.ax"\nuses «Item»', ['ambiguous-reference']],
    ['import * as D from "./dupes.ax"\nuses «D.Repeated»', ['ambiguous-reference']],
    ['import { Group } from "./dupes.ax"\nuses «Group.Same»', ['ambiguous-reference']],
    ['import * as D from "./dupes.ax"\nuses «D.Group.Same»', ['ambiguous-reference']],
    ['import * as D from "./dupes.ax"\nuses «D.Group.Single»', []],
    ['import * as D from "./dupes.ax"\nuses «D.Group.Absent»', ['missing-reference']],
    ['import { Repeated as Item } from "./dupes.ax"\nuses «Item.Child»', ['missing-reference']],
    // Keep owners distinct and stop at a nearer declaration, even if a child is missing.
    ['import { Repeated as Left } from "./dupes.ax"\nimport { Repeated as Right } from "./single.ax"\nuses «Left»\nuses «Right»', ['ambiguous-reference']],
    ['import { Repeated } from "./single.ax"\nimport { Repeated } from "./dupes.ax"\nuses «Repeated»',
     ['ambiguous-import', 'ambiguous-import', 'missing-reference']],
    ['import { Repeated as Item } from "./dupes.ax"\nproject Inner { Item; uses «Item» }', []],
    ['import * as Backend from "./types.ax"\nproject Inner { project Backend {}\nuses «Backend.Api» }', ['missing-reference']],
    ['import { Mode } from "./draft.ax"\nKnown\nmode: Mode = Known',
     ['unvalidated-import', 'unvalidated-reference']],
    // A complete unsupported import competes for the alias but supplies no definition.
    ['import { Api as Gone } from "package"\nuses «Gone»',
     ['unsupported-import', 'missing-reference']],
    ['import { Api as Alias } from "package"\nAlias\nuses «Alias»',
     ['ambiguous-import', 'unsupported-import', 'missing-reference']],
    ['import { Api as Alias } from "package"\nimport { Api as Alias } from "./types.ax"\nuses «Alias»',
     ['ambiguous-import', 'unsupported-import', 'ambiguous-import', 'missing-reference']],
    ['import * as Pack from "package"\nPack',
     ['ambiguous-import', 'unsupported-import']],
    ['import { A as X, B as X } from "./notes.txt"',
     ['ambiguous-import', 'ambiguous-import', 'unsupported-import']],
    ['import { Api } from "axiom:Bad"', ['unsupported-import']],
    ['from "./" import { "bad.txt": { A }, "types.ax": { B } }',
     ['unsupported-import', 'missing-import-name']],
    ['from "./" import { "bad.txt": { A }, "ok.ax": { B as } }', ['open-import']],
    ['import {} from "package"', ['unsupported-import']],
    // The whole clause includes its trivia. A reference ends at the last name.
    ['import { Guide } from "./guide.md" // comment', ['document-import-form']],
    ['import {} from "./guide.md";', ['document-import-form']],
    ['uses «Unknown . Member»   // comment', ['missing-reference']],
    ['uses «Unknown.Über».🐝', ['missing-reference']],
    ['uses «X.Übung»🐝', ['missing-reference']],
    ['uses «É.𐐀B²_٠»', ['missing-reference']],
    ['uses «𐐀Test.𐐜»', ['missing-reference']],
    ['uses «Α.Ж.宇.Ü»', ['missing-reference']],
    ['import { 缺 as Alias } from "./types.ax"', ['missing-import-name']],
    ['import { Item } from "./Ordner Ä 🐝.ax"', ['missing-import']],
    ['import { Known } from \'./say "hello".ax\'', ['missing-import']],
    ['import { Api } from "./present/../absent.ax"', ['missing-import']],
    ['from "./" import { "guide.md": { Alias } }', ['document-import-form']],
    ['from "./" import { "guide.md": * as D }', ['document-import-form']],
    ['from "./" import { "types.ax": { Lost as X } }', ['missing-import-name']],
    ['import { Missing from "types.ax" } from "./"', ['missing-import-name']],
    ['import { { Api from "none.ax" } from "sub/" } from "./"', ['missing-import']],
    ['import { { { Api from "none.ax" } from "inner/" } from "sub/" } from "./"', ['missing-import']],
    ['import { Type } from "./draft.ax"\nvalue: Type = Alpha . Beta', ['unvalidated-import', 'unvalidated-reference', 'unvalidated-value']],
    ['import { T as B } from "./draft.ax"\nuses «B . Field» // comment', ['unvalidated-import', 'unvalidated-reference']],
    // Malformed groups must discard even the first valid alias in both spellings.
    ['from "./" import { "types.ax": { Api } }\nuses «Api.save»', []],
    ['import { Api from "types.ax" } from "./"\nuses «Api.save»', []],
    ['from "./" import { "types.ax": { Api as Alias }, "bad.ax": { Broken as } }\nuses «Alias»',
     ['open-import', 'missing-reference']],
    ['import { Api as Alias from "types.ax"; Other as from "bad.ax" } from "./"\nuses «Alias»',
     ['open-import', 'missing-reference']],
];
const explicit = new Map();
for (const [i, [source]] of cases.entries()) {
    const path = 'item' + i + '.ax';
    const sites = [];
    files[path] = ('// Ä 🐝\n' + source + '\n').replace(/«([^»]+)»|‹([^›]+)›/gu, (_, use, doc, offset) => {
        const token = use ?? doc;
        const start = offset - 2 * sites.length;
        sites.push({ start, end: start + token.length, role: use ? 'use' : 'doc' });
        return token;
    });
    assert.doesNotMatch(files[path], /[«»‹›]/u);
    if (sites.length || /\b(?:uses|connect|doc)\b/u.test(source)) explicit.set(path, sites);
}
for (const [path, text] of Object.entries(files)) writeFileSync(join(base, path), text, { flag: 'wx' });
const sources = Object.entries(files).map(([name, text]) => ({ uri: pathToFileURL(join(base, name)).href, group, text }));
const editor = analyze(sources);
const cliReport = JSON.parse(execFileSync(command, ['check', '.', '--json'], { cwd: base, encoding: 'utf8' }));
assert.deepEqual(cliReport.errors, []);
const issues = new Set(cases.flatMap(([, expected]) => expected));
const bytes = (text, pos) => Buffer.byteLength(text.slice(0, pos), 'utf8');
const entries = cases.map((_, i) => 'item' + i + '.ax');
const combined = JSON.parse(execFileSync(binary, ['workspace', '--json', base, ...entries], { encoding: 'utf8' }));
assert.equal(combined.version, 1);
assert.equal(combined.complete, true);
assert.deepEqual(combined.errors, []);
assert(combined.findings.every(f => f.source === 'original'));

// One combined request must preserve every finding, its ordering and
// the summary. References use the same snapshot as those findings.
const { items, ...metadata } = JSON.parse(execFileSync(binary,
    ['workspace', '--definitions', base, ...entries], { encoding: 'utf8' }));
assert(Array.isArray(items));
// The portable compiler reads the same snapshot without the Rust
// bridge, a folder or access to the process's own input files.
const portable = await createAxiom(execFileSync(binary,
    ['compile', '--target', 'wasm32', '--project', fileURLToPath(new URL('.', import.meta.url)), 'statements.ax'], { maxBuffer: 8 << 20 }));
const buffers = new Map([...Object.entries(files), ['present', null]]);
assert.deepEqual(portable.workspace(buffers, entries), { status: 0, ...combined });
assert.deepEqual(portable.workspace(buffers, entries, 'definitions'), { status: 0, items, ...metadata });
assert.deepEqual({ ...metadata, findings: items.filter(item => 'code' in item) }, combined);
// The diagnostic command must also match findings unrelated to imports,
// including duplicate definitions and project configuration. Compare
// every code without the focused filter used by the navigation report.
const checked = JSON.parse(execFileSync(binary, ['check', '--json', base, ...entries], { encoding: 'utf8' }));
assert.equal(checked.complete, true);
assert.deepEqual(checked.errors, []);
assert.deepEqual(portable.check(buffers, entries), { status: 0, ...checked });
const references = items.filter(item => !('code' in item));
const paths = new Map(Object.keys(files).map(path => [pathToFileURL(join(base, path)).href, path]));
function target({ uri, start, end }) {
    const path = uri.startsWith('axiom:///') ? 'axiom:' + uri.slice('axiom:///'.length) : paths.get(uri);
    assert(path, 'Unexpected definition URI ' + uri);
    return { path, start, end, source: 'original' };
}
const documents = new Map(editor.documents.map(d => [paths.get(d.source.uri), d]));
const byEntry = new Map(entries.map(path => [path, []]));
for (const item of references) {
    assert(Array.isArray(item.targets));
    assert.equal(item.source, 'original');
    assert(Object.hasOwn(files, item.path) || item.path.startsWith('axiom:'), item.path);
    byEntry.get(item.path)?.push(item);
}
let compared = 0;
for (const [path, sites] of byEntry) {
    const model = documents.get(path);
    const location = ({ start, end, role }) => ({ start, end, role: role ?? 'use' });
    const locations = refs => refs.map(location).sort((a, b) => a.start - b.start || a.end - b.end);
    if (explicit.has(path)) {
        assert.deepEqual(locations(model.references), explicit.get(path), 'editor sites ' + files[path]);
        assert.deepEqual(locations(sites), explicit.get(path), 'native sites ' + files[path]);
    }
    // Assignments may have less coverage. Every emitted site still
    // needs an exact editor reference, and every target must agree.
    const seen = new Set();
    for (const site of sites) {
        const label = path + ' ' + files[path].slice(site.start, site.end);
        assert(!seen.has(site.start), 'Duplicate reference ' + label);
        seen.add(site.start);
        const ref = model.references.find(r => r.start === site.start && r.end === site.end);
        assert(ref, 'No editor reference at ' + label);
        // Preserve declaration order, including all ambiguous leaves.
        const targets = editor.resolve(ref).map(target);
        assert.deepEqual(site, { path, ...location(ref), source: 'original', targets }, label);
        ++compared;
    }
}
console.log(compared + ' reference locations and their ordered targets match the editor.');

const sorted = items => items.sort((a,b) => a.start - b.start || a.code.localeCompare(b.code));

const present = pathToFileURL(join(base, 'present')).href;
let direct = 0;
let withDirectories = 0;
for (const [i, [sample, codes]] of cases.entries()) {
    const name = 'item' + i + '.ax';
    const uri = pathToFileURL(join(base, name)).href;
    const text = files[name];
    const imports = editor.documents.find(s => s.source.uri === uri).imports
        .flatMap(entry => entry.complete && entry.specifier ? [entry.specifier] : []);
    assert.deepEqual(sourceImports(uri, text), imports, 'unsaved imports ' + sample);
    assert.deepEqual(JSON.parse(execFileSync(binary, ['imports'], { input: text })).imports, imports, 'native paths ' + sample);
    const beside = sources.filter(s => s.uri !== uri);
    const simplify = findings => sorted(findings.filter(f => issues.has(f.code)).map(
        ({ start, end, code, message, severity }) => ({ start, end, code, message, severity })));
    const expected = simplify(cliReport.findings.filter(f => f.uri === uri));
    assert.deepEqual(expected.map(f => f.code).sort(), [...codes].sort(), sample);
    assert.deepEqual(simplify(editor.findings.get(uri)), expected, 'extension ' + sample);
    const all = findings => sorted(findings.map(({ start, end, code, message, severity }) =>
        ({ start, end, code, message, severity })));
    const expectedAll = all(cliReport.findings.filter(f => f.uri === uri));
    const answer = diagnose(sources, group, uri);
    if (answer) {
        assert.deepEqual(all(answer.get(uri)), expectedAll, 'standalone editor ' + sample);
        ++direct;
    }
    const snapshot = diagnose(sources, group, uri, [present]);
    assert(snapshot, 'missing direct inspection with directory evidence ' + sample);
    assert.deepEqual(all(snapshot.get(uri)), expectedAll, 'directory snapshot ' + sample);
    ++withDirectories;
    if (!answer) assert.match(text, /present\/\.\.\//);
    const live = checkAll(uri, text, beside).findings;
    assert.deepEqual(all(live), expectedAll, 'all editor diagnostics ' + sample);
    assert.deepEqual(all(checked.findings.filter(f => f.path === name)), expectedAll, 'all native diagnostics ' + sample);
    assert.deepEqual(simplify(combined.findings.filter(f => f.path === name)), expected, 'combined ' + sample);
    const single = JSON.parse(execFileSync(binary, ['workspace', '--json', base, name], { encoding: 'utf8' }));
    assert.equal(single.complete, true);
    assert.deepEqual(portable.workspace(buffers, [name]), { status: 0, ...single }, 'portable ' + sample);
    assert.deepEqual(single.errors, []);
    assert.deepEqual(simplify(single.findings.filter(f => f.path === name)), expected, 'native ' + sample);
    // The text protocol keeps its original UTF-8 byte offsets.
    const output = execFileSync(binary, ['workspace', base, name], { encoding: 'utf8' });
    const native = output.split('\n').filter(line => line.startsWith(name + ':')).map(line => {
        const match = /:(\d+)  ([\w-]+)/.exec(line);
        assert(match, line);
        return { start: Number(match[1]), code: match[2] };
    }).filter(f => issues.has(f.code));
    assert.deepEqual(sorted(native), expected.map(f => ({ start: bytes(text, f.start), code: f.code })), sample);
}
// A path that cancels an empty directory needs that directory from the host.
assert.equal(direct, cases.length - 1);
assert.equal(withDirectories, cases.length);
console.log(withDirectories + ' direct queries with the actual directory snapshot.');
console.log(direct + ' of ' + cases.length + ' editor queries accepted without full analysis.');
console.log(checked.findings.length + ' diagnostic rows in the complete check, including duplicate groups.');
console.log(cases.length + ' import and reference cases match the CLI, web editor, extension, native and portable workspaces.');
// A normalized filename can be valid even if a directory cancelled
// by a parent step is missing. That is an input error in both CLIs.
const broken = 'cancel.ax';
writeFileSync(join(base, broken), 'import { Api } from "./missing/../types.ax"\n', { flag: 'wx' });
for (const [file, args] of [[command, ['check', broken, '--json']], [binary, ['workspace', '--json', base, broken]]]) {
    const result = spawnSync(file, args, { cwd: base, encoding: 'utf8' });
    assert.equal(result.status, 2, result.stdout);
    const report = JSON.parse(result.stdout);
    assert.deepEqual(report.errors.map(e => e.code), ['io']);
    if (file === binary) assert.equal(report.complete, false);
}
// The native TypeScript emitter should preserve the same decision
// table as the independently compiled Axiom program. Use the existing
// repository TypeScript compiler on the repository's own model only.
const policy = fileURLToPath(new URL('./import-policy.ax', import.meta.url));
const typescript = execFileSync(binary, ['gen', policy, '--to', 'typescript']);
assert.deepEqual(typescript, execFileSync(command, ['gen', policy, '--to', 'typescript']));
const generated = join(base, 'policy.ts');
writeFileSync(generated, typescript, { flag: 'wx' });
execFileSync(resolve('node_modules/.bin/tsc'), [
    '--strict', '--skipLibCheck', '--target', 'ES2020', '--module', 'ES2020',
    '--outDir', base, generated,
], { cwd: base, stdio: 'inherit' });
writeFileSync(join(base, 'package.json'), '{"type":"module"}', { flag: 'wx' });
const generatedPolicy = await import(pathToFileURL(join(base, 'policy.js')).href);
const report = resolve(trace);
const lines = readFileSync(report, 'utf8').trimEnd().split('\n');
assert.equal(lines.length, 340);
const fields = {
    importDecision: ['fileLevel', 'complete', 'supported', 'available', 'draft', 'document', 'oneWhole', 'anyWhole'],
    exportDecision: ['named', 'supplied'],
    localDecision: ['fileLevel', 'otherImport', 'ownDeclaration'],
    referenceDecision: ['present', 'many', 'fromDraft', 'constraintDraft'],
};
for (const line of lines) {
    const [fn, mask, ordinal, answer] = line.split(' ');
    assert(Object.hasOwn(fields, fn));
    const facts = Object.fromEntries(fields[fn].map((f, i) => [f, !!(Number(mask) & (1 << i))]));
    if (fn === 'exportDecision') facts.decision = generatedPolicy.importIssueMembers[Number(mask) >> 2];
    const decision = generatedPolicy[fn](facts);
    assert.equal(decision, generatedPolicy.importIssueMembers[Number(ordinal)], line);
    assert.equal(generatedPolicy.importCode(decision) || '-', answer, line);
}
console.log('All 340 generated TypeScript decisions match the native report.');
