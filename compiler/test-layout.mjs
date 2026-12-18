// Run after npm run build. The optional prior core is an independent
// reference for the bytes, errors and both UTF-16 position maps.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { root, wasmBridge } from './test-editor-bridge.mjs';
import { createAxiom } from './wasm-host.mjs';

const [baseline] = process.argv.slice(2);
const editor = wasmBridge();
const previous = baseline && wasmBridge(baseline);
const compiler = await createAxiom(readFileSync(join(root, 'target/axiom-readers/axiomc.wasm')));
const files = new Map();
const dirty = [];
let compared = 0;

function compare(source, shared = true) {
    const name = 'case ' + compared++ + '.ax';
    const args = {text: source, from: 'braces', to: 'braces'};
    const actual = editor('surfaceTranslate', args);
    if (previous) assert.deepEqual(actual, previous('surfaceTranslate', args), name);
    if (actual.error) {
        assert.equal(shared, false, name);
        return;
    }
    const again = editor('surfaceTranslate', {...args, text: actual.stored});
    assert.equal(again.stored, actual.stored, name);
    if (!shared) return;
    const {status, output} = compiler.command(['fmt'], [], source);
    assert.equal(status, 0, name);
    assert.equal(Buffer.from(output).toString('utf8'), actual.stored, name);
    files.set(name, source);
    if (source !== actual.stored) dirty.push(name);
}

for (const indent of ['', ' ', '\t ', '    ']) {
    for (const gap of ['', '\n', '\n \t\n\n']) {
        for (const text of [
            'x = 1', 'x = "𝄞𐐀"\t', 'x = "/"', 'y = a / b',
            'x = "\\\"("', 'doc """a   \n\n   }\n"""   ',
            '/*   ]  \n\t}\n */  ', '/* x */ [ "}" ] // 🌠  ',
            "sql'''SELECT (  \n  -- )\n'''", 'z = [1,\n   2]',
        ]) {
            for (const end of ['\n', '', '\n\t\n']) {
                compare('A {\n' + gap + indent + text + '\n' + gap + indent + '}' + end);
            }
        }
    }
}
for (const input of ['', '\t  \n', '\ufeffA\n', 'A {\n    x = 1\n}\n']) compare(input);
for (const input of [
    'type Cat\n', 'type "𐐀"\n', 'type A {\n type: Text\n type Inner\n}\n',
    '\ufeff@draft\t\r\nunfinished (', '@draft\n', 'A (\n', 'a = "open', '/* open',
    'a = "\ud801𐐀\udc00"\ntype B\n', 'a = "\u{f0000}\u{f0800}"\n', 'a = "a\u0000b"\n',
]) compare(input, false);

// The same tree has three presentations. Check every direction including
// both UTF-16 maps when comparing a prior build.
const forms = ['braces', 'indent', 'lines'];
for (const source of [
    'Root {\n    Item {\n        x = "🌙"\n    }\n\n    Item {\n    }\n}\n',
    'A {\n    doc """first\n   last"""\n    at x\n}\n',
    'f: T -> T = {\n    x => x\n}\n',
]) {
    const convert = (from, to, text) => {
        const args = {from, to, text};
        const result = editor('surfaceTranslate', args);
        if (previous) assert.deepEqual(result, previous('surfaceTranslate', args));
        assert.equal(result.error, undefined);
        return result;
    };
    for (const from of forms) {
        const start = convert('braces', from, source);
        for (const to of forms) {
            const result = convert(from, to, start.target);
            assert.equal(result.stored, start.stored);
            const expected = convert('braces', to, source);
            assert.equal(result.target, expected.target);
            assert.deepEqual(result.targetMap, expected.targetMap);
            // An input map omits blank lines. A braces output map includes
            // every physical line, even the empty line at EOF.
            assert.deepEqual(result.map, convert(from, from, start.target).map);
        }
    }
}
for (const [from, text, message] of [
    ['indent', 'A:\n\nB\n', /Indent a body/],
    ['indent', 'A:\n  B\n C\n', /dedent/],
    ['indent', 'A:\n\tB\n', /spaces/],
    ['lines', 'x\n\na\n\na\nat a\n', /#2/],
]) {
    const args = {from, to: 'braces', text};
    const result = editor('surfaceTranslate', args);
    if (previous) assert.deepEqual(result, previous('surfaceTranslate', args));
    assert.match(result.error.message, message);
    assert.equal(result.target, undefined);
}

// Exercise separate files on a single instance, including repeated
// names. Expected changes come from the editor, not from --check.
const first = dirty[0];
const result = compiler.command(['fmt', '--check', ...files.keys(), first], files);
assert.equal(result.status, 1);
assert.equal(Buffer.from(result.output).toString(), [...dirty, first, ''].join('\n'));
const clean = compiler.command(['fmt', '--check'], [], 'A\n');
assert.equal(clean.status, 0);
assert.equal(clean.output.byteLength, 0);
console.log(compared, 'editor cases,', files.size, 'portable comparisons,', dirty.length, 'changed files',
    previous ? 'with previous editor' : '');
