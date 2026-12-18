// The index uses bytes, the editor core uses token ordinals. Their
// public views must agree down to the UTF-16 span of each member.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { createEditor } from './wasm-host.mjs';
import { root, trackedSources, wasmBridge } from './test-editor-bridge.mjs';

const core = wasmBridge();
const editor = createEditor(() => new WebAssembly.Module(
    readFileSync(join(root, 'target/axiom-readers/axiomc.wasm'))));
const input = (text, file = 'main.ax') => ({uri: 'file:///work/' + file, text});
let count = 0;
function check(text, file) {
    const source = input(text, file);
    const actual = editor.structure(source);
    assert.ok(actual, file ?? text);
    assert.deepEqual(actual, core('structure', {source}), file ?? text);
    count++;
    return actual;
}

const signature = 'T = {a,b}\nf: T -> T ! {} = ';
function diagram(body) {
    const text = signature + body;
    const source = input(text);
    const args = {documents: [core('parseSource', {source})], uri: source.uri};
    const {cases} = check(text).functions[0].body;
    const {routes} = core('routes', args);
    const {flows} = core('flows', args);
    return {
        cases: cases.map(c => [c.label, c.body.kind]),
        routes: routes.map(r => r.kind),
        ports: flows[0].nodes[0].ports.map(p => p.name),
    };
}
for (const [body, expected] of [
    ['{ a => "🙂; =>"; b => { let x = "b"; return x }; a => return a }', ['"🙂; =>"', 'x', 'a']],
    ['{ a => { match f(a): T { a => return b } }\n b => f(\n a\n ) }', [null, 'f(\n a\n )']],
    ['{ a => {}\n b => { return } }', [null, null]],
]) {
    const text = signature + body;
    const rows = check(text).functions[0].body.cases;
    assert.deepEqual(rows.map(({ result }) => result && text.slice(result.start, result.end)), expected);
}
const once = diagram('{ a => return b }');
assert.deepEqual(once, {cases:[['a', 'return']], routes:['input'], ports:['a', 'b']});
assert.deepEqual(diagram('{\n    a => return b\n}'), once);
const nested = '{ a => match f(value: a): {a, b} { a => return b } }';
assert.deepEqual(diagram(nested), {
    cases: [['a', 'match']], routes: ['input', 'match'], ports: ['a', 'b'],
});
const choice = check(signature + nested).functions[0].body.cases[0].body;
assert.equal(choice.subject, 'f(value: a)');
assert.deepEqual(choice.domain.members.map(m => m.name), ['a', 'b']);
assert.equal(choice.block.cases[0].body.text, 'b');
const bind = check(signature + '{ (a, b) in (T,T) => return f(x: "=>") }').functions[0].body.cases[0];
assert.deepEqual(bind.binds, ['a', 'b']);
assert.equal(bind.within.fields.length, 2);

const text = '@draft \r\n// 🐝\r\nT = {"🐝", "a\\"b"}\r\nf: T → Result ! {Storage}\r\n';
const {sets, functions: [fn]} = check(text);
for (const item of [...sets[0].set.members, fn, fn.input, fn.output]) {
    assert.equal(text.slice(item.start, item.end), item.name);
}
assert.equal(fn.output.name, 'Result');
assert.deepEqual(fn.effects, ['Storage']);
assert.equal(fn.body, null);
for (const ext of ['md', 'mdx', 'jsx']) {
    assert.deepEqual(check(text, 'input.' + ext), {sets:[], functions:[]});
}
const type = expression => check('R = ' + expression).sets[0].set;
assert.equal(type('(T)').kind, 'name');
assert.equal(type('(T,)').kind, 'record');
assert.equal(type('(x: T)').fields[0].name, 'x');
assert.equal(type('List(A.B, (T | {a,b}))').args[0].name, 'A.B');
assert.equal(type('2 of A.B').count, 2);
assert.deepEqual(type('∅').members, []);
assert.equal(type('A | (B)').options[1].name, 'B');
assert.equal(type('List(T, x: T)').kind, 'unknown');
for (const n of [63, 64, 200]) {
    assert.equal(type('List('.repeat(n) + 'T' + ')'.repeat(n)).kind, n < 64 ? 'apply' : 'unknown');
}
const deep = '{ a => match a: T '.repeat(90) + '{ a => return b }' + ' }'.repeat(90);
let step = check(signature + deep).functions[0].body.cases[0].body;
for (let n = 1; n < 64; n++) {
    assert.equal(step.kind, 'match');
    step = step.block.cases[0].body;
}
assert.equal(step.kind, 'other');
const source = input(signature + deep);
const {flows} = core('flows', {documents:[core('parseSource', {source})], uri:source.uri});
assert.ok(flows[0].nodes.some(n => n.kind === 'source' && n.label.startsWith('match')));
assert.equal(check('f: A ! {} -> B').functions[0].output, null);
for (const value of [signature + nested, 'f: (t: List(T), p: (A | B)) → {ok, err} ! {}', 'T = {"a", "b"}']) {
    for (let i = 0; i <= value.length; i++) check(value.slice(0, i));
}
for (const broken of ['\0', '\ud800']) assert.equal(editor.structure(input(broken)), null);
console.log(count + ' structure comparisons');

if (process.argv[2]) {
    const old = wasmBridge(process.argv[2]);
    let items = 0, files = 0;
    for (const file of trackedSources()) {
        const text = readFileSync(join(root, file), 'utf8');
        const result = check(text, file);
        const previous = old('structure', {source: input(text, file)});
        if (file === 'test/fixtures/doc-html.axiom') {
            // The old reader treated the whole signature as the input.
            const [save] = result.functions;
            assert.equal(save.input.name, 'Draft');
            assert.equal(save.output.name, 'SaveResult');
            const ascii = text.replace('Draft → SaveResult', 'Draft -> SaveResult');
            assert.deepEqual(check(ascii, file), old('structure', {source: input(ascii, file)}));
        } else assert.deepEqual(result, previous, file);
        files++;
        items += result.sets.length + result.functions.length;
    }
    console.log(files + ' files, ' + items + ' sets and functions');
}
