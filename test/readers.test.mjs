// Exercise the shipped entry points without axiom_core.wasm. Standalone
// token queries also run without a copy of the extension's Rust bridge.
import assert from 'node:assert/strict';
import { copyFileSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, test } from 'node:test';
import { pathToFileURL } from 'node:url';

const dir = mkdtempSync(join(tmpdir(), 'axiom-buffer-'));
after(() => rmSync(dir, { recursive: true, force: true }));
for (const [name, files] of [['src', ['syntax', 'readers']], ['web', ['core', 'highlight', 'readers', 'notation-map']]]) {
    mkdirSync(join(dir, name));
    writeFileSync(join(dir, name, 'package.json'), JSON.stringify({ type: name === 'web' ? 'module' : 'commonjs' }));
    for (const file of files) {
        const path = name + '/' + file + '.js';
        copyFileSync(new URL('../out/' + path, import.meta.url), join(dir, path));
    }
}
const { tokenize, docReferences, checkBuffers } = await import(pathToFileURL(join(dir, 'src/syntax.js')));
const { sourceImports, check, editorDocument } = await import(pathToFileURL(join(dir, 'web/core.js')));
const { read, fileLinks } = await import(pathToFileURL(join(dir, 'web/readers.js')));
const imports = text => sourceImports('file:///folder/model.ax', text);

test('extension preserves the exact UTF-16 buffer, positions, comments and recovery', () => {
    const text = '\uFEFF😀 \ud800 a\0b \uFFFD {"\\\udfff"]} //🐝\r\n(\u{f0000})';
    const result = tokenize(text);
    assert.deepEqual(result.tokens.map(t => t.text),
        ['😀', '\ud800', 'a', '\0', 'b', '\uFFFD', '{', '"\\\udfff"', ']', '}', '\n', '(', '\u{f0000}', ')']);
    for (const t of result.tokens) assert.equal(text.slice(t.start, t.end), t.text);
    assert.deepEqual([...result.pairs], [[6, 9], [11, 13]]);
    assert.deepEqual(result.findings.map(f => f.code), ['unexpected-close']);
    assert.deepEqual(result.comments.map(c => text.slice(c.start, c.end)), ['//🐝\r']);
    assert.deepEqual(tokenize('(').findings.map(f => f.code), ['open-bracket']);
    assert.deepEqual(tokenize(')').findings.map(f => f.code), ['unexpected-close']);
});

test('documentation lookup includes builtins, skips code and offsets subsequent references', () => {
    const text = '\u0000\ud800😀 $My.𐐀Name \n~~~ax\n$Hide\n~~~\n' + '`$AlsoHidden` $Text $Other';
    const base = 307;
    assert.deepEqual(docReferences(text, base), ['My.𐐀Name', 'Text', 'Other'].map(name => {
        const start = base + text.indexOf(name);
        return { start, end: start + name.length, path: name.split('.') };
    }));
    assert.throws(() => docReferences(text, -1), RangeError);
    assert.throws(() => docReferences(text, Number.MAX_SAFE_INTEGER), RangeError);
});

test('discovery preserves prefix and order, with no permission to load a dependency', () => {
    assert.deepEqual(imports('from "../" import { "x.ax": { A }, "y.md": Guide }\n' +
        'import { from from "a.ax"; { B as D from "b.ax" } from "sub/" } from "./"\n' +
        'import { C } from "axiom:ui"\nfrom "./types.ax" import C\n' +
        'import { C } from "./types.ax"'),
        ['../x.ax', '../y.md', './a.ax', './sub/b.ax', 'axiom:ui', './types.ax', './types.ax']);
    assert.deepEqual(imports('import { X } from "./\\uD83D\\uDC1D\\u002Eax"; import D from "a\\ud800.md"'),
        ['./🐝.ax', 'a\ud800.md']);
    assert.deepEqual(imports("from '../can\\'t.ax' import X"), ["../can't.ax"]);
});

test('an incomplete group cannot leak a valid prefix, independent lines still contribute', () => {
    const before = 'import X from "./before.md"';
    const after = 'import { T } from "./after.ax"';
    for (const bad of [
        'import { A, from "x.ax" } from "./"',
        'import { A from "a.ax", B from "../b.ax" } from "./"',
        'import { A from "a.ax", B from "a//b.ax" } from "./"',
        'from "./" import { "a.ax": {A}, "b.ax": B }',
        'import { A from "a.ax"; { B from "b.ax" } from "bad" } from "./"',
        'import { Left as Right from "a.md" } from "./"',
        'import { A } from "./unterminated', 'import { B } from """./b.ax"""',
        'import { B } from "./b.ax" extra', 'import { A', ']', '{',
        'project Local { import { T } from "./private.ax" }',
        'doc "import { T } from \'hidden.ax\'"', '// import X from "ignored.md"',
    ]) {
        assert.deepEqual(imports([before, bad, after].join('\n')), ['./before.md', './after.ax'], bad);
    }
    assert.deepEqual(imports('doc "setup" ' + after), ['./after.ax']);
    assert.deepEqual(imports('\ufeff@draft\t\r\n' + before), []);
    for (const uri of ['file:///Intro.MD?query', 'file:///Guide.mdx#part', 'file:///Demo.jsx', 'example.md']) {
        assert.deepEqual(sourceImports(uri, before), []);
    }
});

test('the reader distinguishes capacity failure from an empty answer', () => {
    assert.deepEqual(read('imports', ''), { imports: [] });
    assert.equal(read('imports', 'import X from "ok.md"\nimport Y from "' + 'a'.repeat(4096) + '"'), null);
    assert.equal(read('tokens', '('.repeat(10001)), null);
    assert.equal(read('docrefs', ' '.repeat(1939997)), null);
    assert.throws(() => read('compile', ''), TypeError);
});

// Use only the exported clients in the isolated directory. A Rust
// fallback for any successful query would fail these tests.
const group = 'file:///work';
const uri = group + '/folder/app.ax';
const source = (text, path = uri) => ({ uri: path, text, group });
function checkBoth(text, beside = []) {
    const extension = checkBuffers([source(text), ...beside]);
    assert(extension instanceof Map, text);
    const web = check(uri, text, beside);
    assert.deepEqual(web, extension.get(uri));
    return web;
}

test('both editors diagnose unsaved changes and forget earlier contents without loading Rust', () => {
    const text = '// 😀\nimport { Size } from "../types.ax"\nuses Size\n';
    const definitions = source('Size = 1..4', group + '/types.ax');
    assert.deepEqual(checkBoth(text, [definitions]), []);
    definitions.text = 'Other';
    const changed = checkBoth(text, [definitions]);
    assert.deepEqual(changed.map(f => [f.code, text.slice(f.start, f.end)]),
        [['missing-import-name', 'Size'], ['missing-reference', 'Size']]);
    assert.deepEqual(checkBoth(text).map(f => f.code), ['missing-import', 'missing-reference']);
    definitions.text = '@draft\nSize';
    assert.deepEqual(checkBoth(text, [definitions]).map(f => f.code), ['unvalidated-import', 'unvalidated-reference']);
    definitions.text = 'Size';
    assert.deepEqual(checkBoth(text, [definitions]), []);
});

test('duplicate evidence belongs to the whole group and its own scope', () => {
    const text = 'namespace App { x = 1\nx = 2 }\nnamespace Next { x = 1 }';
    const got = checkBoth(text);
    const at = text.indexOf('x');
    assert.deepEqual(got, [at, text.indexOf('x', at + 1)].map(start => ({
        start, end: start + 1, code: 'conflicting-value', severity: 'error', message: 'Conflicting values for App.x.'
    })));
    for (const [a, b, c] of [['1','2','name'], ['1','name','2'], ['name','1','2'], ['1.0','1','01']]) {
        const found = checkBoth('x = ' + a + '\nx = ' + b + '\nx = ' + c);
        assert.equal(found.filter(f => f.code === 'ambiguous-definition').length, 3);
        assert(!found.some(f => f.severity === 'error'));
    }
    assert.deepEqual(checkBoth('project P {}\nproject P {}').map(f => f.code), [
        'ambiguous-definition', 'ambiguous-project-configuration',
        'ambiguous-definition', 'ambiguous-project-configuration'
    ]);
});

test('an interrupted declaration never consumes an independent later diagnostic', () => {
    const text = '"\n]\n(\nuses Missing\n// 🐝\n/*';
    assert.deepEqual(checkBoth(text).map(f => [f.code, text.slice(f.start, f.end), f.severity]), [
        ['open-string', '"', 'information'], ['unexpected-close', ']', 'error'],
        ['open-bracket', '(', 'information'], ['missing-reference', 'Missing', 'information'],
        ['open-comment', '/*', 'information'],
    ]);
    assert.deepEqual(checkBoth('x: Number = true').map(f => f.message), ['Value does not belong to the declared set for x.']);
    assert.deepEqual(checkBoth('T = {a, b}\nx: T = b'), []);
    assert.deepEqual(checkBoth('T = {a, b}\nx: T = absent').map(f => f.message), ['Missing reference: absent']);
    assert.deepEqual(checkBoth('x = 2\ny: Bool = -> x').map(f => f.code), ['invalid-value']);
});

test('contracts and calls use the defining scope, even when an import changes', () => {
    const text = 'import { choose } from "../types.ax"\nMode = {other}\nx = choose(safe)';
    const defs = source('Mode = {safe}\nchoose: Mode -> Text ! {}', group + '/types.ax');
    assert.deepEqual(checkBoth(text, [defs]), []);
    defs.text = 'Mode = {other}\nchoose: Mode -> Text ! {}';
    const found = checkBoth(text, [defs]);
    assert.deepEqual(found.map(f => [f.code, text.slice(f.start, f.end)]), [['missing-reference', 'safe']]);
    const contract = '// 🐝\nf: (Text, A) -> R ! {E.Task}\nA\ng: Text -> Text';
    assert.deepEqual(checkBoth(contract).map(f => [f.code, contract.slice(f.start, f.end)]), [
        ['missing-reference', 'R'], ['missing-reference', 'E.Task'], ['missing-effects', 'g']
    ]);
    assert.deepEqual(checkBoth('g: Text -> Text ! {}'), []);
    assert.deepEqual(checkBoth('import View from "../view.jsx"\ndraw: Text -> View ! {}').map(f => f.code),
        ['missing-import']);
});

test('a supported signature cannot mask a pending whole-file check', () => {
    const ok = source('f: (Text, Text) -> Text ! {}');
    for (const s of ['x = f(1,)', 'x = f(,1)', 'x = f(g(a), b)', 'x = f(a, regex"[")',
        'f: Text -> Text ! {A,}', 'f: () -> Text ! {}', 'f: Text -> Text ! {} = { x => x }']) {
        const unknown = source(s, group + '/opaque.ax');
        for (const pair of [[ok, unknown], [unknown, ok]]) assert.equal(checkBuffers(pair), null, s);
    }
});

test('the UI library supplies actual events without hiding unfinished editable files', () => {
    const imports = 'import { Button, Flag } from "axiom:ui"\ndark: Flag = off\n';
    const toggle = imports + 'Button Key { press { dark = on } }';
    assert.deepEqual(checkBoth(toggle), []);
    assert.deepEqual(checkBoth(toggle.replace('= on', '= typo')).map(f => f.message), ['Missing reference: typo']);
    assert.deepEqual(checkBoth(toggle.replace('press', 'hover')).map(f => f.message), ['Missing reference: on']);
    const clash = toggle + '\nButton Key { press { dark = off } }';
    const messages = checkBoth(clash).map(f => f.message);
    for (const path of ['Key', 'Key.press', 'Key.press.dark']) {
        assert.equal(messages.filter(m => m === 'Multiple definitions: ' + path + '; resolution remains open.').length, 2);
    }
    assert(messages.includes('Missing reference: off') && messages.includes('Missing reference: on'));
    const complex = source('f: Text -> Text ! {} = { x => x }', group + '/ui.axiom');
    assert.equal(checkBuffers([source(toggle), complex]), null);
    assert.equal(checkBuffers([complex, source(toggle)]), null);
});

test('a flat regex must be complete and the next buffer keeps its own delimiters', () => {
    assert.deepEqual(checkBoth('x: {true} = find("A2", regex"[0-9]+")'), []);
    assert.deepEqual(checkBoth('x = find(other, regex"b")').map(f => f.message),
        ['Missing reference: find', 'Missing reference: other']);
    assert.deepEqual(checkBoth('x = find("x", regex"' + 'x'.repeat(128) + '")\nuses Missing\n(')
        .map(f => f.code), ['missing-reference', 'open-bracket']);
    for (const body of ['[', '[z-a]', '(a)', 'a{3}', '\\d', 'ü', 'x'.repeat(129)]) {
        assert.equal(checkBuffers([source('x = find("x", regex"' + body + '")')]), null, body);
    }
});

test('directory evidence is explicit, scoped and local to one call', () => {
    const tree = group + '/folder/present';
    const input = source('import { Item } from "./present/../types.ax"');
    const entries = [input, source('Item', group + '/folder/types.ax')];
    assert.equal(checkBuffers(entries), null);
    assert.deepEqual(checkBuffers(entries, [tree]).get(uri), []);
    assert.deepEqual(check(uri, input.text, entries.slice(1), [tree + '/']), []);
    assert.equal(checkBuffers(entries), null);
    for (const dirs of [[uri], [tree, tree], ['file:///elsewhere/present'], [tree + '/a%2Fb'], [uri + '/nested']]) {
        assert.equal(checkBuffers(entries, dirs), null);
    }
    assert.equal(checkBuffers([source(null)]), null);
});

test('an unsupported or incomplete snapshot never publishes partial editor findings', () => {
    for (const sources of [
        [source('uses X'), source('X', 'file:///different/outside.ax')],
        [source('uses X'), source('X', group + '/bad%2Fpath.ax')],
        [source('uses X'), source('X', group + '/f.ax'), source('Y', group + '/%66.ax')],
        [source('import X from "../../outside.md"')],
        [source('uses X'), source('X', group + '/axiom.axiom')],
        [source('uses X'), source('X', group + '/f.ax'), source('Inner', group + '/f/group.ax')],
        [source('uses X\nconfig C { name = "text" }')],
        [source('uses X\nf: Text -> Text ! {} = { x => x }')],
        [source('uses X\n\ud800')],
    ]) assert.equal(checkBuffers(sources), null);
});


// Exercise the extension's actual model adapter separately, copying its
// lazy bridge but leaving the Rust binary out of the installation.
const extension = join(dir, 'extension');
mkdirSync(extension);
writeFileSync(join(extension, 'package.json'), '{"type":"commonjs"}');
for (const file of ['core', 'readers', 'imports', 'analysisOwner', 'rustBridge', 'syntax', 'editor', 'editor-policy', 'traceability', 'implementation-policy']) {
    copyFileSync(new URL('../out/src/' + file + '.js', import.meta.url), join(extension, file + '.js'));
}
const native = await import(pathToFileURL(join(extension, 'core.js')));

test('both editors construct the same scoped document without loading Rust', () => {
    const settings = { uri: 'file:///folder/axiom.ax', text: 'Axiom { surface = braces }' };
    const source = { uri: 'file:///folder/model.ax', group: 'editor', text:
        'import { A as X } from "./🐝.ax"\nproject P { doc "$X.y" x: X = X.y }\nY\n' };
    const model = native.parseSource(source, settings);
    assert.deepEqual(model, editorDocument(source, settings));
    assert.deepEqual(model.declarations.map(d => d.path), [['P'], ['P', 'x'], ['Y']]);
    assert.deepEqual(model.regions.map(r => r.scope), [[], ['P']]);
    assert.equal(model.declarations[1].annotation[0].text, 'X');
    assert.deepEqual(model.declarations[1].value.map(t => t.text), ['X', '.', 'y']);
    assert.equal(model.references[0].role, 'doc');
    assert.deepEqual(model.references[0].scope, ['P']);
    for (const ref of model.references) assert.equal(source.text.slice(ref.start, ref.end), ref.path.join('.'));
    const { localSpan, importedSpan } = model.imports[0].bindings[0];
    assert.equal(source.text.slice(localSpan.start, localSpan.end), 'X');
    assert.equal(source.text.slice(importedSpan.start, importedSpan.end), 'A');
    assert(native.builtinNames.has('ℝ'));
    assert.equal(native.parseSource({ ...source, text:'@draft\nX {' }).draft, true);
    assert.equal(native.parseSource({ ...source, uri: 'view.jsx' }).document.format, 'jsx');
    assert.equal(native.documentModule(source, 'mdx').document.format, 'mdx');
    assert.deepEqual(native.parse({ ...source, uri: 'guide.md' }).declarations.map(d => d.name), ['P', 'x', 'Y']);
});

test('one incomplete edit discards every document item without affecting a later edit', () => {
    for (const suffix of ['X {', 'import { A from "ok.ax", B from "../bad.ax" } from "./"', 'Y = json"["']) {
        assert.equal(read('document', 'A = 1\n' + suffix), null);
        assert.equal(native.parseSource({ uri:'sample.ax', text:'A = 1' }).declarations.length, 1);
    }
});


const { definitionTargets, importUri, isFileScoped } = await import(pathToFileURL(join(extension, 'imports.js')));
const makeModel = (path, text, group = 'editor') => native.parseSource({uri:'file:///project/' + path, text, group});

test('definition requests and import addresses work with the Rust binary absent', () => {
    const entry = makeModel('page.ax','import { Shape as Box } from "./α + %.ax"\n' +
        'import Guide from "./intro.md"\nuses Box.side\ndoc "$Guide"');
    const target = makeModel('%CE%B1%20%2B%20%25.ax','Shape { side: Integer\nside: Natural }');
    const guide = makeModel('intro.md','# Title\n');
    const docs = [entry, target, guide];
    const go = at => definitionTargets(docs,entry,at);
    const text = entry.source.text;
    assert.equal(isFileScoped(entry), true);
    assert.equal(isFileScoped(makeModel('legacy.pseudo','Plain')), false);
    assert.equal(importUri(entry,entry.imports[0]),target.source.uri);
    for (const name of ['Shape', 'Box']) {
        assert.deepEqual(go(text.indexOf(name)),[target.declarations[0]]);
    }
    assert.deepEqual(go(text.indexOf('α')), [{ uri: target.source.uri, start: 0, end: 0 }]);
    assert.deepEqual(go(text.indexOf('side')), target.declarations.slice(1));
    assert.equal(go(text.indexOf('$Guide'))[0].uri,guide.source.uri);
    docs[1] = makeModel('%CE%B1%20%2B%20%25.ax','Shape { changed }');
    assert.deepEqual(go(text.indexOf('side')), []);
    docs[1] = makeModel('%CE%B1%20%2B%20%25.ax','Shape { side }','other');
    assert.deepEqual(go(text.indexOf('side')), []);
    assert.deepEqual(go(text.indexOf('α')), []);
    docs[1] = target;
    assert.deepEqual(go(text.indexOf('side')), target.declarations.slice(1));
    assert.deepEqual(fileLinks(entry).map(link=>link.uri), [target.source.uri,guide.source.uri]);
});

test('the source file of a continued member and a legacy scope survive navigation', () => {
    const use = makeModel('use.ax','import { home } from "./home.axiom"\nuses home.pc.name');
    const child = makeModel('home/pc.ax','pc { name = "alpha" }');
    const outer = makeModel('home.axiom','home');
    const docs = [child,outer,use];
    assert.deepEqual(definitionTargets(docs,use,use.source.text.indexOf('name')), [child.declarations[1]]);
    const old = makeModel('caller.pseudo','uses Type.field');
    const source = makeModel('source.pseudo','Type { field }');
    const elsewhere = makeModel('foreign.pseudo','Type { field }','other');
    assert.deepEqual(definitionTargets([elsewhere,source,old],old,old.source.text.indexOf('Type')), [source.declarations[1]]);
});


const editing = await import(pathToFileURL(join(extension, 'editor.js')));
function suggestions(text, others = [], name = 'current.ax') {
    const at = text.indexOf('¦');
    assert(at >= 0);
    const current = makeModel(name, text.replace('¦',''));
    return editing.complete([current, ...others], current, at).map(x => x.label);
}

test('completion reads the current namespace and the defining scope without Rust', () => {
    const api = makeModel('api.ax','project Api { v: Text }\nHidden = {cold, warm, gone}\nMode = Hidden \\ {gone}');
    const imports = 'import { Mode as M } from "./api.ax"\nimport * as Remote from "./api.ax"\n';
    const current = imports + 'Hidden = {unrelated}\nmode: M = ¦';
    assert.deepEqual(suggestions(current, [api]), ['cold','warm']);
    assert.deepEqual(suggestions(current, [makeModel('api.ax','Mode = {hot}')]), ['hot']);
    assert.deepEqual(suggestions(imports + 'mode: Remote.Mode = ¦', [api]), ['cold','warm']);
    assert.deepEqual(suggestions(imports + 'doc "$Remote.Api.¦"', [api]), ['v']);
    assert.deepEqual(suggestions('from "./api.ax" import ¦', [api]), ['Api','Hidden','Mode']);
    assert.deepEqual(suggestions('import { Api, ¦ } from "./api.ax"', [api]), ['Hidden','Mode']);
    assert.deepEqual(suggestions('import { Api } from "./¦"', [api]), ['./api.ax']);
    assert.deepEqual(suggestions('project Api { outer }\nproject X { project Api { fresh }\n x = Api.¦ }'), ['fresh']);
    assert.deepEqual(suggestions('project Api { a }\nproject Api { b }\nx = Api.¦'), []);
    assert.deepEqual(suggestions('project Site { uses ¦ }', [makeModel('legacy.pseudo','project Server {}')], 'page.pseudo'), ['Server']);
});

test('finite lists use first position, last spelling and exact decimals without Rust', () => {
    const source = 'A = {a, b, true, "true", 1, 0.3, -0, 9007199254740993}\n' +
        'B = {+0, 1e0, false, 3.0e-1, "a", 9007199254740992}\n';
    assert.deepEqual(suggestions(source + 'v: A ∪ B = ¦'),
        ['"a"', 'b', 'true', '"true"', '1e0', '3.0e-1', '+0', '9007199254740993', 'false', '9007199254740992']);
    assert.deepEqual(suggestions(source + 'v: (A ∩ B) \\ {1} = ¦'), ['"a"', '3.0e-1', '+0']);
    assert.deepEqual(suggestions(source + 'v: A | B & ∅ = ¦'),
        ['"a"', 'b', 'true', '"true"', '1e0', '3.0e-1', '+0', '9007199254740993']);
    assert.deepEqual(suggestions('v: {x} & {y} = ¦'), []);
    assert.deepEqual(suggestions('v: ∅ = ¦'), []);
    assert(suggestions('A = B\nB = A\nv: A = ¦').includes('A'));
});

test('mixed finite filters use scalar identity and never treat Bool as a range', () => {
    const values = 'A = {true, "true", red, 0.5, -2, false, null, 1, 1.0}\n';
    const candidates = expr => suggestions(values + 'v: ' + expr + ' = ¦');
    assert.deepEqual(candidates('Integer & A'), ['-2', '1.0']);
    assert.deepEqual(candidates('A & Natural'), ['1.0']);
    assert.deepEqual(candidates('Number & A'), ['0.5', '-2', '1.0']);
    assert.deepEqual(candidates('A & -2..1 by 1.5'), ['-2', '1.0']);
    assert.deepEqual(candidates('A & Bool'), ['true', 'false']);
    assert.deepEqual(candidates('A \\ Bool'), ['"true"', 'red', '0.5', '-2', 'null', '1.0']);
    assert.deepEqual(candidates('A \\ Number'), ['true', '"true"', 'red', 'false', 'null']);
    assert.deepEqual(candidates('(A & Bool) | (A & Natural)'), ['true', 'false', '1.0']);
    assert.deepEqual(candidates('({red, blue} \\ {red}) | {red, blue}'), ['blue', 'red']);
    assert.deepEqual(candidates('(A & Natural) | {true, 1}'), ['1', 'true']);
});

test('semantic tokens share one current definition snapshot without Rust', () => {
    const source = 'import { Mode as Choice } from "./api.ax"\n' +
        'project World {\n colour: Choice = red\n name: Text\n}\nuses World\ndoc "$World.colour"\n';
    const entry = makeModel('page.ax', source);
    const marks = api => editing.highlights([entry, api], entry)
        .map(t => [source.slice(t.start,t.end), t.type, ...t.modifiers].join(' '));
    const first = marks(makeModel('api.ax','Mode = {red, blue}'));
    for (const item of ['Choice enum declaration','Choice enum','red enumMember','Text type defaultLibrary',
        'World namespace documentation','colour property documentation']) assert(first.includes(item), item);
    const second = marks(makeModel('api.ax','Mode = {blue}'));
    assert(!second.includes('red enumMember'));
    assert.deepEqual(editing.highlights([],makeModel('later.ax','@draft\nX {')), []);
});


test('membership and lifted decimal suggestions run in the extension with no Rust module', () => {
    const values = 'All = {-1, 0, 0.1, 0.15, 0.2, 1.5, 2}\n';
    assert.deepEqual(suggestions(values + 'n: All & 0..1 by 0.1 = ¦'),['0','0.1','0.2']);
    assert.deepEqual(suggestions(values + 'n: Natural & All = ¦'),['0','2']);
    assert.deepEqual(suggestions('n: {1,2,3} * 0 = ¦'),['0']);
    assert.deepEqual(suggestions('n: {-1, 3} * 0.5 + 0.1 = ¦'),['-0.4','1.6']);
    assert.deepEqual(suggestions('n: {"one", "\\u006fne", "🕊", "\\ud83d\\udd4a"} = ¦'),
        ['"\\u006fne"','"\\ud83d\\udd4a"']);
    const entry = 'import { Choice } from "./list.ax"\nn: Choice = ¦';
    const lib = makeModel('range.ax','Even = Integer by 2');
    const list = makeModel('list.ax','import { Even } from "./range.ax"\nChoice = {1,2,3,4} & Even');
    assert.deepEqual(suggestions(entry,[list,lib]),['2','4']);
    assert.deepEqual(suggestions(entry,[list,makeModel('range.ax','Even = 1.. by 2')]),['1','3']);
    const huge = 'Word = -9223372036854775808..9223372036854775807\n';
    const input = makeModel('input.ax',huge+'Label = regex"[a-z]+"\nf: Text -> Text ! {}\nx = f(hello)');
    const tokens = editing.highlights([input], input);
    assert(!tokens.some(t=>t.type==='enum'));
    assert(tokens.some(t=>t.type==='function'));
});

const traceability = await import(pathToFileURL(join(extension, 'traceability.js')));

test('anchors respect Unicode word boundaries, last hash and original UTF-16 spans', () => {
    const text = '🦉\r\n' + [
        '// @axiom implements "../🐝#?\\u002Eax#Api.𐐀"',
        ' * @axiom implements \'./can\\\'t.axiom#Plan\' */',
        'const hidden = "// @axiom implements invalid"',
        '# @axiom implements\u0301 "ignored"',
        '/ @axiom implements fake',
        '// @axiom implements "./spec.ax#x..y"',
        '# @axiom implements invalid',
        '// @other implements "./spec.ax#Plan"',
    ].join('\r\n');
    const source = {uri:'file:///project/src/code.ts', text, group:'editor'};
    const items = traceability.parseImplementationAnchors(source);
    assert.equal(items.length, 4);
    assert.deepEqual(items[0].path, ['Api','𐐀']);
    assert.equal(items[0].target, '../🐝#?.ax#Api.𐐀');
    assert.equal(text.slice(items[0].targetSpan.start,items[0].targetSpan.end), '../🐝#?\\u002Eax#Api.𐐀');
    assert.equal(traceability.implementationTargetUri(source,items[0]), 'file:///project/%F0%9F%90%9D%23%3F.ax');
    assert.equal(traceability.implementationTargetUri(source,items[1]), "file:///project/src/can't.axiom");
    assert.equal(items[2].specifier,undefined);
    assert.equal(items[3].targetSpan,undefined);
});

test('one batch resolves each current implementation or issues one warning without Rust', () => {
    const code = {uri:'file:///project/app.ts', group:'editor', text:[
        'bad', '"./file.md#Api"', '"./absent.ax#Api"', '"./draft.ax#Api"',
        '"./types.ax#Unknown"', '"./types.ax#Api.both"', '"./types.ax#Api.ok"',
        '"./other.ax#Api"', '"./a+b.ax#Allowed"', '"./other.pseudo#Name"'
    ].map(t => '// @axiom implements ' + t).join('\n')};
    const docs = [
        makeModel('types.ax', 'project Api { ok: Text\nboth: Text\nboth: Integer }'),
        makeModel('other.ax','project Api {}','another folder'),
        makeModel('draft.ax','@draft\nproject Api {}'),
        makeModel('a%2Bb.ax','Allowed = {yes}'),
        makeModel('other.pseudo','Name = {old}')
    ];
    const result = traceability.analyzeImplementationAnchors([code],docs);
    assert.deepEqual(result.links.map(l => l.target.name),['ok','Allowed','Name']);
    assert.deepEqual(result.findings.get(code.uri).map(f => f.code),[
        'invalid-implementation-anchor','unsupported-implementation-target','missing-implementation-spec',
        'unvalidated-implementation-target','missing-implementation-target','ambiguous-implementation-target',
        'missing-implementation-spec'
    ]);
    assert.equal(result.links[1].target.uri,docs[3].source.uri);
});

test('unsaved edits invalidate links while diagnostics, F12, completion and tokens use the new domain', () => {
    const group = 'file:///project';
    const code = {uri:group+'/code.rs',group,text:'// @axiom implements "./api.ax#Mode"'};
    const entry = makeModel('use.ax','import { Mode } from "./api.ax"\nv: Mode = red\n', group);
    const current = text => makeModel('api.ax',text,group);
    const old = current('Mode = {red, blue}');
    const fresh = current('\nMode = {green}');
    for (const api of [old, fresh]) {
        const docs = [entry, api];
        const trace = traceability.analyzeImplementationAnchors([code],docs);
        assert.equal(trace.links[0].target.start,api.declarations[0].start);
        assert.deepEqual(definitionTargets(docs,entry,entry.source.text.lastIndexOf('Mode')), [api.declarations[0]]);
        const checks = checkBuffers(docs.map(m=>m.source)).get(entry.source.uri);
        assert.deepEqual(checks.map(f => f.code), api === old ? [] : ['missing-reference']);
        const labels = editing.complete(docs,entry,entry.source.text.indexOf('red')).map(i=>i.label);
        assert.deepEqual(labels, api === old ? ['red','blue'] : ['green']);
        const marked = editing.highlights(docs,entry).some(t=> t.type === 'enumMember' && entry.source.text.slice(t.start,t.end) === 'red');
        assert.equal(marked, api === old);
    }
    const renamed = current('Changed = {green}');
    assert.equal(traceability.analyzeImplementationAnchors([code],[renamed]).links.length,0);
    code.text = code.text.replace('#Mode','#Changed');
    assert.equal(traceability.analyzeImplementationAnchors([code],[renamed]).links[0].target.name,'Changed');
    const plain = Array.from({length:2000},(_,n)=>({uri:group+'/'+n+'.ts',text:'let x = 1',group}));
    assert.equal(traceability.analyzeImplementationAnchors(plain,[entry,entry]).findings.size,2000);
});
