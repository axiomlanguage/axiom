// Share the traversal, but compare different token representations. With
// a previous core, compare both modes against the old parser as well.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { isDeepStrictEqual } from 'node:util';
import { root, trackedSources, wasmBridge } from './test-editor-bridge.mjs';
import { createEditor } from './wasm-host.mjs';

const [baseline] = process.argv.slice(2);
const core = wasmBridge();
const old = baseline && wasmBridge(baseline);
const editor = createEditor(() => new WebAssembly.Module(
    readFileSync(join(root, 'target/axiom-readers/axiomc.wasm'))));
let compared = 0, direct = 0;
function equal(actual, expected, label) {
    if (isDeepStrictEqual(actual, expected)) return;
    for (const key of new Set([...Object.keys(expected), ...Object.keys(actual)])) {
        const a = actual[key], b = expected[key];
        if (Array.isArray(a) && Array.isArray(b)) {
            const i = a.findIndex((v, j) => !isDeepStrictEqual(v, b[j]));
            if (i >= 0) assert.deepEqual(a[i], b[i], label + ' ' + key + '[' + i + ']');
            assert.equal(a.length, b.length, label + ' ' + key);
        } else assert.deepEqual(a, b, label + ' ' + key);
    }
    assert.fail(label);
}

function check(text, wantDirect, file = 'active.ax', settings) {
    const source = {uri: 'file:///workspace/' + file, text, group: 'workspace'};
    const label = file + ' ' + JSON.stringify(text.slice(0, 70));
    const input = {source, settings};
    const regular = core('parseSource', input);
    const strict = core('parseSourceStrict', input);
    if (old) {
        equal(regular, old('parseSource', input), 'regular ' + label);
        equal(strict, old('parseSourceStrict', input), 'strict ' + label);
    }
    equal({...strict, findings: []}, {...regular, findings: []}, 'strict structure ' + label);
    const actual = editor.parseDocument(source, settings);
    if (wantDirect !== undefined) assert.equal(actual !== null, wantDirect, label);
    if (actual) {
        equal(actual, regular, 'direct ' + label);
        direct++;
    }
    compared++;
    return strict;
}

// Every prefix is a possible buffer, including a lone UTF-16 surrogate.
// Read the same URI again after every refused edit.
const edits = [
    '\uFEFF// 😀\r\nf(a, b) = { doc markdown"$a $Other.x"\n z = f(a, b) }\nq: Q',
    'Child\nParent p { Child, Child { x = Q } }\nParent p { Child }',
    'type House { in Site, Zone.A\nuses App.Main\nx: Map(Key, Value) }',
    'a: (Item, Item) -> List(Item) ! {IO, Store.Read} = { x => x }\nnext = 8',
    'from "../" import { "🐝.ax": { A as B }, "docs.md": Guide }',
    'x = Grid(1, 3)\ny = find("abc", regex"bc")\nz = matches(v, regex"a+")',
    'show(Style.item, Card.draw)\nshow Angle = Dial\n@show(Palette)',
    'x: List<Map<Foo,Bar>>\ny = {yes, no}\nz = Other',
];
for (const text of edits) {
    for (let i = 0; i <= text.length; i++) check(text.slice(0, i));
}
const settings = {uri: 'file:///workspace/axiom.axiom', text: 'Axiom { notation = en }'};
// A plus enters its single loop body directly. The same URI must
// recover from an over-budget expression without leaking a prefix.
for (const pattern of [String.raw`\w+-\d{2}`, String.raw`[\W]+\w`, String.raw`\w{2,}`]) {
    check('name = regex"' + pattern + '"', true);
}
for (const pattern of [String.raw`\w{3}`, String.raw`[\W]{3,}`, String.raw`(\w+){500}`]) {
    check('before: Text\nname = regex"' + pattern + '"', false);
}
check(String.raw`name = regex"\w+"`, true);
check('convert: X to Y does {}', false, 'custom.ax', settings);
const fn = check('f(a, b) = { x = a, b\n doc "$a" }\nnext: A, last: B', true);
assert.deepEqual(fn.declarations.map(d => [d.name, d.scope]), [
    ['a', ['@0']], ['b', ['@0']], ['x', ['@0']], ['next', []], ['last', []],
]);
assert.deepEqual(fn.references.map(r => [r.path.join('.'), r.role]), [
    ['f', undefined], ['a', undefined], ['b', undefined], ['a', 'doc'], ['A', undefined], ['B', undefined],
]);
assert.deepEqual(fn.findings.map(f => f.code), ['unverified-function-body', 'unverified-expression']);
const reopened = check(edits[1], true);
assert.deepEqual(reopened.declarations.filter(d => d.name.startsWith('Child ')).map(d => d.name),
    ['Child 1', 'Child 2', 'Child 3']);
const shows = check(edits[6], true);
assert.deepEqual(shows.findings.map(f => f.code), Array(3).fill('retired-show'));
for (const n of [127, 128, 129, 130]) {
    const text = 'X {'.repeat(n) + 'inside: X' + '}'.repeat(n) + '\nafter: Y';
    const model = check(text, n <= 128);
    assert.equal(model.findings.filter(f => f.code === 'analysis-limit').length, Number(n > 128));
    assert.equal(model.declarations.some(d => d.name === 'inside'), n <= 128);
    assert.deepEqual(model.declarations.at(-1).path, ['after']);
}
if (old) {
    for (const file of trackedSources()) check(readFileSync(join(root, file), 'utf8'), true, file);
}
console.log(compared + ' documents in both modes, ' + direct + ' direct results compared');
