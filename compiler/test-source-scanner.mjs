// Run after npm run build. The optional frozen Wasm provides the previous
// tokenizer as an independent reference during the scanner migration.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { root, trackedSources, wasmBridge } from './test-editor-bridge.mjs';
import { docReferences, tokenize } from '../out/src/syntax.js';
import { sourceImports } from '../out/web/core.js';

const args = process.argv.slice(2);
const repository = args.at(-1) === '--repository';
if (repository) args.pop();
const [compiler, baseline] = args;
assert(compiler && args.length <= 2,
    'usage: node compiler/test-source-scanner.mjs AXIOMC [OLD_CORE.wasm] [--repository]');
const native = [resolve(compiler), 'tokens'];
if (process.env.AXIOM_RUNNER) native.unshift(process.env.AXIOM_RUNNER);
const decoder = new TextDecoder('utf-8', { fatal: true });

const web = wasmBridge();
const old = baseline && wasmBridge(baseline);
let compared = 0;
function scan(input, args = [], status = 0) {
    const result = spawnSync(native[0], [...native.slice(1), ...args], { input, cwd: root, maxBuffer: 8 << 20 });
    assert.ifError(result.error);
    assert.equal(result.status, status, String(result.stderr || '') + String(result.stdout).slice(0, 180));
    if (status === 0) return JSON.parse(decoder.decode(result.stdout));
    assert.match(decoder.decode(result.stdout), /^outline at byte [0-9]+: [^\n]+\n$/);
}

function compare(name, text, editorOnly = false) {
    const editor = tokenize(text);
    const lexed = { ...editor, pairs: [...editor.pairs] };
    for (const token of lexed.tokens) {
        assert(token.start < token.end && token.end <= text.length, name);
        assert.equal(text.slice(token.start, token.end), token.text, name);
    }
    assert.deepEqual(web('tokenize', { text }), lexed, name + ' web');
    if (old) assert.deepEqual(old('tokenize', { text }), lexed, name + ' frozen');
    if (!editorOnly) assert.deepEqual(scan(text), lexed, name + ' native');
    compared++;
    return lexed;
}

assert.deepEqual(compare('empty', ''), { tokens: [], findings: [], comments: [], pairs: [] });
const unicode = compare('names', '\ufeff𐐀٢_²\u00a0\u1680\u2000\u200a\u2028\u2029\u202f\u205f\u3000中\u0085😀\u0301\r\n');
assert.deepEqual(unicode.tokens.map(t => [t.kind, t.text]), [
    ['id', '𐐀٢_²'], ['id', '中'], ['symbol', '\u0085'], ['symbol', '😀'], ['symbol', '\u0301'], ['newline', '\n'],
]);
assert.equal(unicode.tokens[0].start, 1);
const comments = 'x//😀\r\n/* first /* nested */y*/ //EOF';
const skipped = compare('comments', comments);
assert.deepEqual(skipped.comments.map(t => comments.slice(t.start, t.end)), ['//😀\r', '/* first /* nested */', '//EOF']);
assert.deepEqual(skipped.tokens.map(t => t.text), ['x', '\n', 'y', '*', '/']);

const tags = 'doc"x" todo\'a\' import"m" from"f" tag "no" 𐐀₂"\\😀" sql\'\'\'one\n//two\'\'\'';
const tagged = compare('tags', tags).tokens;
assert.deepEqual(tagged.filter(t => t.kind === 'id').map(t => t.text), ['doc', 'todo', 'import', 'from', 'tag']);
assert.deepEqual(tagged.filter(t => t.kind === 'foreign').map(t => tags.slice(t.contentStart, t.contentEnd)),
    ['\\😀', 'one\n//two']);
compare('escaped delimiters', '"a\\"b" \'c\\\'d\' "before\\\nafter" html"""\\\"""\nend"""');
compare('trailing escape', "tag'''start\\");
compare('empty content', '"" \'\' """""" \'\'\'\'\'\'');
compare('draft', '@draft\nproject 𐐀 { doc "😀 $Missing"\n] \n@unfinished');
const signs = compare('signs', '-> => <= >= != == .. :: <> → ⇒ ∪ ∩ ∖ ∅').tokens;
assert.deepEqual(signs.map(t => t.text), '-> => <= >= != == . . : : < > → ⇒ ∪ ∩ ∖ ∅'.split(' '));
const numbers = compare('numbers', '0..1 2. 3e 4e+ 5.0E- 6.e-2 7E+02 8.05e-10 9e0x 13E--4 .5 +007').tokens;
assert.deepEqual(numbers.filter(t => t.kind === 'number').map(t => t.text),
    ['0', '1', '2', '3', '4', '5.0', '6', '2', '7E+02', '8.05e-10', '9e0', '13', '4', '5', '007']);
compare('English', 'a union b intersect c without d to e does f gives 1 through 3\nx plus y times z\n');
compare('lanes', ' '.repeat(4093) + '𐐀("😀", /* x */ 6.25e-1)');

const recovered = compare('recovery', '{([)] ] tag"😀\n/*');
assert.deepEqual(recovered.pairs, [[2, 4]]);
assert.deepEqual(recovered.comments, [{ start: 15, end: 17 }]);
assert.deepEqual(recovered.findings.map(f => [f.code, f.start, f.end, f.severity]), [
    ['open-string', 8, 12, 'information'], ['open-comment', 15, 17, 'information'],
    ['unexpected-close', 3, 4, 'error'], ['unexpected-close', 6, 7, 'error'],
    ['open-bracket', 0, 1, 'information'], ['open-bracket', 1, 2, 'information'],
]);
assert.deepEqual(compare('pairs', '({[]})()').pairs, [[0, 5], [1, 4], [2, 3], [6, 7]]);
compare('private scalars', '\u{f0000} \u{f07ff} \u{f0800}"\u{f0800}𐐀"');
const units = compare('editor buffer', '\ud800"\\\udfff" \u{f0000} \u{f0800} \udc00 //\ud800', true);
assert.deepEqual(units.tokens.map(t => [t.start, t.end]), [[0, 1], [1, 5], [6, 8], [9, 11], [12, 13]]);
compare('editor zero', 'a\u0000b', true);

for (const file of ['examples/foreign.axiom', 'examples/numerics.axiom', 'lib/operators.axiom', 'skills/problem-model/model.axiom']) {
    const text = readFileSync(resolve(root, file), 'utf8');
    const expected = compare(file, text);
    if (file === 'examples/foreign.axiom') {
        assert.deepEqual(scan('', [file]), expected);
        assert.deepEqual(scan(text, ['-']), expected);
    }
}

for (const bad of ['a\u0000b', Buffer.of(0xc0, 0x80), Buffer.of(0xed, 0xa0, 0x80), Buffer.of(0xf0, 0x9f)]) scan(bad, [], 1);
const full = ' '.repeat(1_939_996 - 4) + '😀';
assert.deepEqual(scan(full).tokens, [{ start: full.length - 2, end: full.length, kind: 'symbol', text: '😀' }]);
scan(full + ' ', [], 1);
assert.equal(scan('('.repeat(10_000) + ')'.repeat(10_000)).pairs.length, 10_000);
scan('('.repeat(10_001), [], 1);
if (repository) {
    const files = trackedSources();
    let tokens = 0, imports = 0, references = 0;
    for (const path of files) {
        const input = readFileSync(resolve(root, path), 'utf8');
        tokens += compare(path, input).tokens.length;
        const uri = 'file:///' + path;
        // No web loadCore call here. Every ordinary buffer must be
        // handled by the Axiom reader, including the compiler sources.
        const paths = sourceImports(uri, input);
        const model = web('parseSource', { source: { uri, group: 'editor', text: input } });
        assert.deepEqual(paths, model.imports.flatMap(entry => entry.complete && entry.specifier ? [entry.specifier] : []), path);
        imports += paths.length;
        const refs = docReferences(input, 37);
        assert.deepEqual(refs, web('docReferences', { text: input, base: 37 }), path);
        references += refs.length;
    }
    console.log(files.length + ' repository sources and ' + tokens + ' tokens matched');
    console.log(imports + ' paths and ' + references + ' documentation references matched without loading the web core');
}
console.log(compared + ' scanner comparisons plus native file, encoding and limit checks passed' + (old ? ' with frozen Wasm' : ''));
