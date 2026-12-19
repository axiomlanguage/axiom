// Compare the byte-index reader with the token adapter. Pass a frozen
// core predating the migration to check both adapters independently.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { createEditor } from './wasm-host.mjs';
import { root, wasmBridge } from './test-editor-bridge.mjs';

const core = wasmBridge(), old = process.argv[2] && wasmBridge(process.argv[2]);
const editor = createEditor(() => new WebAssembly.Module(
    readFileSync(join(root, 'target/axiom-readers/axiomc.wasm'))));
let checked = 0, direct = 0, slices = 0;
function compare(text, expectedPaths) {
    const source = {uri: 'file:///test/main.ax', text, group: 'test'};
    const model = core('parseSource', {source});
    const strict = core('parseSourceStrict', {source});
    assert.deepEqual(model.imports, strict.imports, text);
    if (old) {
        assert.deepEqual(model, old('parseSource', {source}), 'document ' + text);
        assert.deepEqual(strict, old('parseSourceStrict', {source}), 'strict ' + text);
        if (['import', 'from'].includes(model.tokens[0]?.text)) {
            const args = {tokens:model.tokens, start:0, end:model.tokens.length, scope:[]};
            assert.deepEqual(core('parseImport', args), old('parseImport', args), 'tokens ' + text);
            slices++;
        }
    }
    const actual = editor.parseDocument(source);
    if (actual) {
        assert.deepEqual(actual, model, 'byte index ' + text);
        direct++;
    }
    if (expectedPaths) {
        assert.deepEqual(editor.read('imports', text)?.imports, expectedPaths, 'discovery ' + text);
        assert.deepEqual(model.imports.filter(i => i.complete).map(i => i.specifier), expectedPaths, 'file ' + text);
    }
    checked++;
    return model.imports;
}

const flat = 'from "./types.ax" import Value as Alias';
const front = 'from "../" import { "🐝.ax": { A as B, C, }, "x.md": Guide, "other.ax": * as D }';
const back = 'import { A from "a.ax"; { B as D from "b.ax"; { E from "e.ax" } from "z/" } from "x/"\n' +
    'from from "b.ax", Guide as Guide from "x.MDX", * as Y from "lib.ax" } from "./"';
const paths = ['./a.ax', './x/b.ax', './x/z/e.ax', './b.ax', './x.MDX', './lib.ax'];
const [first] = compare(front, ['../🐝.ax', '../x.md', '../other.ax']);
const raw = span => front.slice(span.start, span.end);
assert.equal(raw(first.specifierSpan), '🐝.ax');
assert.equal(raw(first.listSpan), ' A as B, C, ');
assert.deepEqual(first.bindings.map(b => [b.kind,raw(b.importedSpan), raw(b.localSpan)]),
    [['named', 'A', 'B'], ['named', 'C', 'C']]);
assert.deepEqual(compare(back, paths).map(i => i.pathPrefix), ['./','./x/','./x/z/','./','./','./']);
assert.equal(compare('project Inner { ' + back + ' }', [])[0].complete, false);
const pending = compare('import { A, B as } from "./x.ax"', [])[0];
assert.deepEqual(pending.bindings.map(i => i.local), ['A']);
const suffix = 'from "./d.ax" import A as ';
const open = compare(suffix, [])[0];
assert.equal(open.listSpan.end, suffix.length);
assert.deepEqual(open.bindings, []);
// A comma outside a group ends a statement in the document reader.
const [complete] = compare('from "./d.ax" import A, B as ', ['./d.ax']);
assert.deepEqual(complete.bindings.map(i => i.local), ['A']);
compare('import { A } from "./a\\u002Eax"', ['./a.ax']);
compare("from '../can\\'t.ax' import * as API", ["../can't.ax"]);

function nested(n) {
    return 'import { ' + '{ '.repeat(n - 1) + 'A from "a.ax"' + ' } from "s/"'.repeat(n - 1) +
        '; Z from "z.ax" } from "./"';
}
for (const n of [1, 2, 31, 32]) compare(nested(n), ['./' + 's/'.repeat(n - 1) + 'a.ax', './z.ax']);
for (const invalid of [
    nested(33), nested(70), back.replace('e.ax', '../e.ax'), back.replace('x/', 'a//'),
    back.replace('Guide as Guide', 'Guide as Other'), back.replace('E from', 'E as from'),
    back.replace('x/', '/x/'), back.replace('b.ax', './b.ax'), back.replace('z/', 'z'),
    back.replace('lib.ax', 'lib.ax/'), front.replace('other.ax', 'b//x.ax'),
    front.replace('other.ax', 'x:y.ax'), front.replace('other.ax', 'a/../b.ax'),
    front.replace('* as D', 'D'), front.replace('other.ax', 'd\\u002F..\\u002Fb.ax'),
]) {
    const [header] = compare(invalid, []);
    assert.equal(header.complete, false);
    assert.deepEqual(header.bindings, []);
    assert.equal(header.pathPrefix, undefined);
    assert.equal(header.specifier, invalid.startsWith('from') ? '../' : './');
    compare('import A from "a.md"\n' + invalid + '\nimport B from "b.md"', ['a.md','b.md']);
}

// Changes in the middle of a statement can turn a name into a keyword,
// move an alias or leave just one half of a UTF-16 surrogate pair.
const texts = new Set();
for (const value of [flat, front, back, 'import { A as B } from "./"', 'import * as NS from "x.ax"',
    'from "./f.jsx" import View', 'from "./a.ax" import { A, B }', 'import { X } from "./\\u00e4.ax"']) {
    for (let i = 0; i <= value.length; i++) {
        texts.add(value.slice(0, i));
        texts.add(value.slice(0, i) + value.slice(i + 1));
    }
}
for (const text of texts) compare(text);
console.log(checked + ' import edits, ' + direct + ' direct documents, ' + slices + ' token slices');
