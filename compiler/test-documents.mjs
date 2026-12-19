// Call the full core directly to compare its token-index adapter with
// the native byte reader. The editor normally tries the byte reader first.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createEditor } from './wasm-host.mjs';
import { root, trackedSources, wasmBridge } from './test-editor-bridge.mjs';

const editor = createEditor(() => new WebAssembly.Module(readFileSync(process.argv[2])));
const callCore = wasmBridge(process.argv[3]);
assert.deepEqual(editor.builtins(), callCore('builtinNames', {}));
const totals = { files: 0, declarations: 0, references: 0, imports: 0, regions: 0, findings: 0, tokens: 0 };
for (const file of trackedSources()) {
    const source = { uri: 'file:///editor/' + file, text: readFileSync(root + file, 'utf8'), group: 'editor' };
    const actual = editor.parseDocument(source);
    assert(actual, 'declined ' + file);
    assert.deepEqual(actual, callCore('parseSource', {source}), file);
    for (const key of Object.keys(totals)) if (key !== 'files') totals[key] += actual[key].length;
    totals.files++;
}
console.log('Axiom documents', JSON.stringify(totals));

const examples = [
    'Example "@draft" { Inner { x: Text = "local" } }\nExample other { x: Text = "outer" }',
    "Example '@123' { value = 3 }",
    '', '  // hi🐝\r\n', '\uFEFF@draft \t\r\nnot { ("ready', 'todo "Hi"',
    'doc markdown"🐝 $Text $X.Y" type Box { value: List(T), read: X -> Y }',
    'project App { namespace N { Name } } component View { x: X = f(y: N.Name) }',
    'Point { x: Integer, y: Integer }\nPoint now { x = 2 }',
    'Mode = {safe, compact}\nnow Mode\ntarget Mode old',
    'config { file = "🐝" }\neffect IO\nservice Store { requires load: X -> Unit ! {IO} }',
    'type Type { in Site, Zone\nuses App.Main }',
    'Child\nParent p { Child, Child { sibling: T = local } }',
    'Child\nParent p { Child }\nParent p { Child }',
    'Child\nParent p { Box x { Child } }\nParent p { Box x { Child } }',
    '"Text" label { field: Integer }',
    '"ℕ" quantity',
    'f: Text -> Unit ! {}\nf(a, b) = todo "finish"\ng(x) = { a = x\n doc "$x" }',
    'project J { import { X } from "./a.ax" }',
    'import { A as X, B, } from "a.ax"   ',
    'from "../" import { "🐝.ax": { A as B }, "y.md": Guide, "z.ax": * as Z }',
    'import { from from "a.ax"; { B as D from "b.ax" } from "sub/" } from "./"',
    'import { Guide from "readme.MD", * as API from "api.ax" } from "../"',
    'from "./types.ax" import T as Type  // trailing',
    'import * as NS from "axiom:values"',
    'from "Tree.JSX" import View',
    'from "./api.ax" import ', 'from "module.MDX" import  ', 'from "./folder/" import',
    'import { Api } from "./"', 'import { A, B as C } from "../assets/🐝/"  \n',
    '"two words": Integer = 123\n"key": Domain = f(p: test.x)',
    'x = json\'{"x":["a",2]}\'\ny = svg"<path d=\'M0 0\'/>"',
    'a = regex"(ok|done)"\nb = find("42", regex"\\d+")\nc = language"basic_1"',
    'value: Text = "😀"\nuses A.B\ndoc markdown"$𐐀Name, $A.B, \u0060$hidden\u0060"',
    'a: (A, B) -> List(C) ! { IO, Store.Read } = { (a,b) => { return a } }',
    'data: 2 of Values by 2 = Grid(0, 2)\nx = Named(label: Item, flag: true)',
    ...[60, 61, 62, 63, 64, 125, 126, 127].map(n => ' '.repeat(n) + '"🐝" = 4\nuses Δ.x'),
];
for (const text of examples) {
    const source = { uri: 'file:///folder/sample.ax', text };
    const actual = editor.parseDocument(source);
    assert(actual, 'declined ' + text);
    assert.deepEqual(actual, callCore('parseSource', {source}), text);
}
for (const ext of ['md', 'mdx', 'JSX']) {
    const source = { uri: 'file:///folder/example.' + ext + '?rev=2', text: '@draft\nnot { ready' };
    assert.deepEqual(editor.parseDocument(source), callCore('parseSource', {source}));
}
for (const text of [
    'X\nx = (', 'X\n}', 'X\n/*', 'X\nimport { Y } from', 'X\nimport { A from "a.ax", B from "../b.ax" } from "./"',
    'X\ny = regex"["', 'X\ny = regex"(a{500}){500}"', 'X\ny = json"{,"', 'X\ny = language"UPPER"',
    'X\nv = svg"<path"', 'X\nx: List<T>', 'X\ny = "\u0000"', 'X\ny = "\ud800"',
    'X {'.repeat(129) + '}'.repeat(129), ' '.repeat(1939997),
]) assert.equal(editor.parseDocument({uri:'a.ax', text}), null, text.slice(0, 60));
console.log('Direct, opaque and declined document cases passed');

// Reuse one URI across edits. Only the current settings text and the
// identity of the settings file itself can enable the default reader.
const held = { uri: 'file:///folder/axiom.axiom', text: readFileSync(root + 'axiom.axiom','utf8') };
const sample = { uri: 'file:///folder/main.ax', text: 'x = Other' };
for (const text of [held.text, 'Axiom { notation = en }', held.text,
    'Axiom { "signs" { "->" = "to" } }', '@draft\n[', 'Axiom {']) {
    const settings = { ...held, text };
    const result = editor.parseDocument(sample, settings);
    if (text === held.text || text.startsWith('@draft')) {
        assert.deepEqual(result, callCore('parseSource', {source:sample, settings}));
    } else assert.equal(result, null);
}
const custom = { ...held, text: 'Axiom { notation = en }' };
assert.deepEqual(editor.parseDocument(custom, custom), callCore('parseSource', {source:custom, settings:custom}));
console.log('Settings changes keep the same document identity');
