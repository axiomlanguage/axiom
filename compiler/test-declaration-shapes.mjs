// Compare both editor views of declarations, including partial source,
// then compare the native report with the strict syntax verdicts.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { parseSource, parseSourceStrict } from '../out/src/core.js';
import { root, trackedSources, wasmBridge } from './test-editor-bridge.mjs';

const args = process.argv.slice(2);
const repository = args.at(-1) === '--repository';
if (repository) args.pop();
const [compiler, baseline] = args;
assert(compiler && args.length <= 2,
    'usage: node compiler/test-declaration-shapes.mjs AXIOMC [OLD_CORE.wasm] [--repository]');
const native = [resolve(compiler), 'workspace', '--declarations'];
if (process.env.AXIOM_RUNNER) native.unshift(process.env.AXIOM_RUNNER);
const web = wasmBridge();
const old = baseline && wasmBridge(baseline);

function editors(path, text) {
    const source = { uri: pathToFileURL(path).href, text };
    const regular = parseSource(source), strict = parseSourceStrict(source);
    for (const [op, result] of [['parseSource', regular], ['parseSourceStrict', strict]]) {
        assert.deepEqual(web(op, { source }), result, path + ' web ' + op);
        if (old) assert.deepEqual(old(op, { source }), result, path + ' frozen ' + op);
    }
    assert.deepEqual(strict.declarations, regular.declarations, path + ' strict must retain partial declarations');
    return strict;
}

function span(tokens) {
    if (!tokens) return null;
    return tokens.length ? [tokens[0].start, tokens.at(-1).end] : [];
}

function expected(path, model) {
    const unverified = new Set(model.findings.filter(f => f.code === 'unverified-expression').map(f => f.start));
    return model.declarations.filter(d => ['value', 'function'].includes(d.kind)).map(d => {
        // The editor has no explicit assignment flag. When no value survived
        // look for a trailing '=' after the name or last annotation token.
        const boundary = d.annotation?.at(-1)?.end ?? d.end;
        const assigned = d.value !== undefined ||
            model.tokens.find(t => t.start >= boundary && t.text !== ':')?.text === '=';
        return {
            path, start: d.start, end: d.end, source: 'original', role: 'declaration', kind: d.kind,
            assigned, verified: !unverified.has(d.start), annotation: span(d.annotation), value: span(d.value),
        };
    });
}

function structures(path, model) {
    return model.declarations.filter(d => ['set', 'instance', 'now', 'target'].includes(d.kind)).map(d => {
        const type = d.annotation?.[0];
        const unnamed = d.kind === 'instance' && type?.start === d.start && type.end === d.end;
        const ordinal = unnamed ? Number(d.name.slice(type.text.length + 1)) : null;
        if (unnamed) {
            assert(Number.isSafeInteger(ordinal) && ordinal > 0);
            assert.equal(d.name, type.text + ' ' + ordinal);
        }
        return { path, start: d.start, end: d.end, source: 'original', role: 'structure',
            kind: d.kind, annotation: span(d.annotation), ordinal };
    });
}

const base = mkdtempSync(resolve(tmpdir(), 'axiom-shapes-'));
function run(folder, file) {
    return spawnSync(native[0], [...native.slice(1), folder, file], {
        encoding: 'utf8', maxBuffer: 32 << 20,
    });
}
// Most repository sources use explicitly named parts. Exercise the
// contextual cases independently of comparing the same grammar twice.
let headsChecked = 0;
function checkStructure(file, text, labels, recovery = false) {
    const path = resolve(base, file), source = { uri: pathToFileURL(path).href, text };
    writeFileSync(path, text, { flag: 'wx' });
    const model = recovery ? parseSourceStrict(source) : editors(path, text);
    if (recovery) {
        // The old parser counted an abandoned header before checking its
        // boundary. Current clients count only accepted siblings.
        for (const [op, result] of [['parseSource', parseSource(source)], ['parseSourceStrict', model]]) {
            assert.deepEqual(web(op, { source }), result);
            assert.equal(result.declarations.at(-1).name, 'Row 1');
            if (old) assert.equal(old(op, { source }).declarations.at(-1).name, 'Row 2');
        }
    }
    const listed = model.declarations.filter(d => ['set', 'instance', 'now', 'target'].includes(d.kind));
    assert.deepEqual(listed.map(d => d.kind + ' ' + d.name), labels, file);
    const result = run(base, file);
    assert.ifError(result.error);
    assert([0, 1].includes(result.status), result.stdout.slice(0, 400));
    const report = JSON.parse(result.stdout);
    assert(report.complete);
    const items = report.items.filter(i => i.path === file && i.role === 'structure');
    assert.deepEqual(items, structures(file, model), file);
    for (const [i, item] of items.entries()) {
        assert(item.start < item.end && item.end <= text.length);
        if (item.ordinal) assert.equal(text.slice(item.start, item.end) + ' ' + item.ordinal, listed[i].name);
    }
    headsChecked += items.length;
    return report;
}

let count = 0;
function fixture(name, lines, verified) {
    const file = name + '.ax', path = resolve(base, file), text = lines.join('\n');
    writeFileSync(path, text, { flag: 'wx' });
    const model = editors(path, text);
    const result = run(base, file);
    assert.ifError(result.error);
    assert([0, 1].includes(result.status), name + ': ' + result.stderr);
    const report = JSON.parse(result.stdout);
    if (verified === null) {
        assert.equal(result.status, 1);
        assert.equal(report.complete, false);
        assert(model.findings.some(f => f.code === 'open-bracket' || f.code === 'unexpected-close'));
        return;
    }
    assert.equal(report.complete, true, result.stdout);
    const want = expected(file, model);
    assert.equal(want.length, lines.length, name);
    assert.deepEqual(want.map(d => d.verified), lines.map(() => verified), name + ' strict syntax');
    const actual = report.items.filter(item => item.role === 'declaration').sort((a, b) => a.start - b.start);
    assert.deepEqual(actual, want, name + ' native');
    count += want.length;
}

try {
    fixture('ordinary', [
        'namespace N { module M { service S { config { a = 1 } } } }',
        'requires input: Text', 'provides check: Text -> Bool ! {}',
        'Exit = {0, 1, 2}', 'Empty = {}', 'None = ∅',
        'Both = (A | B.C) & {x, "y", -1,} \\ D', 'More = A ∪ (B ∩ C)',
        'x: A | {1} = 1', 'y: Text', 'z = -2', 'plus = +2.5e-2',
        'copy: Number = -> Shape.gap', 'ref = → N.M.value',
        'Paws = 2 of Color', 'Trio = 3 of {a, b}', 'paws: 2 of Color = white + black',
        'f: A -> B ! {E, F.G}', 'g: A | B → {1} ! {}', 'h: 2 of Color -> B',
    ], true);
    fixture('quoted 🐝', [
        '// 😀 before the name\r\n𐐀ren: /*tag*/ Text = "-> = ! {"',
        '"font-size": Text = "1em"', 'Color = regex"#[0-9a-f]{6}"', 'Doc = language"markdown"',
        'shader: Snippet = glsl"""x -> y\nz = "!"\n"""', 'data = json\'{"x":1}\'',
        'ok = matches("x", regex"x")', 'found: Bool = find("x42", regex"\\d+")',
        'contract: (\n A | B.C\n) → Text ! {\n IO, F.G\n} // after',
        'Items = {\n  "🌊", /* contents */ "a",\n}',
    ], true);
    fixture('ranges', [
        'Low = ..-9', 'High = +3..', 'Half = 0..10 by 2 * 0.5', 'Scale = -1..+9 + 3 by 2 * -4',
        'Nested = ' + '2 of '.repeat(96) + 'Color', 'Deep = ' + '('.repeat(64) + 'A' + ')'.repeat(64),
    ], true);
    fixture('products', [
        'a: (A, B) -> C ! {}', 'b: (N.A, (B, C)) -> List(A | B) ! {IO}',
        'c: List((A, List(B))) -> (C, D.E) ! {}', 'd: List(A) | {empty}',
        'e: (List(A), (B | C), {x,y}) -> List(List(C))',
        'f: ' + 'List('.repeat(63) + '(A, B)' + ')'.repeat(63) + ' -> A',
        'g: (\n A,\n List(B)\n) -> List(A) ! {}',
    ], true);
    // The outer comma separates the set C from the signature.
    fixture('after-contract', ['m: A -> B, C'], true);
    checkStructure('after-arrow.ax', 'm: A -> B, C', ['set C']);
    // Syntax alone cannot decide exhaustiveness or result membership.
    fixture('tables', [
        'a: State -> Flag ! {} = { on => yes; off => no }',
        'b: (State, Flag) -> Bool ! {} = {\n(on, yes) => true\n(off, no) => false\n}',
        'c: Bool -> Flag ! {} = { true => yes; false => yes; }',
        'd: State -> Flag ! {} = { ' + Array.from({ length: 62 }, (_, i) => 's' + i + ' => yes').join('; ') + ' }',
    ], true);
    const chain = n => 'x => { ' + 'if x { return yes } '.repeat(n) + 'return no }';
    fixture('guards', [
        'a: Bool -> D ! {} = { ' + chain(61) + ' }',
        'b: R -> D ! {} = { x in R => {\nif not x.ok { return yes }\nreturn no\n} }',
        'c: (Integer, Integer) -> D ! {} = { (x, y) in (Integer, Integer) => { if x > y { return yes } return no } }',
        'd: (Bool, R) -> D ! {} = { (x, y) => { if x { return yes } if y.ok { return no } return yes } }',
    ], true);
    fixture('bad-guards', [
        'a: Bool -> D ! {} = { ' + chain(62) + ' }',
        'b: Bool -> D ! {} = { x in R => { if x { return yes } return no } }',
        'c: Bool -> D ! {} = { x => { if x { return yes } } }',
        'd: (Bool, Bool) -> D ! {} = { (x, x) => { if x { return yes } return no } }',
        'e: Bool -> D ! {IO} = { x => { if x { return yes } return no } }',
        'f: Bool -> D ! {} = { x => { if x { return call(x) } return no } }',
        'g: (Bool, Bool) -> D ! {} = { (x, y) => { if x > y { return yes } return no } }',
    ], false);
    fixture('affine', [
        'a: A -> B ! {} = { x in A => 10 + 7 * x }',
        'b: A -> B ! {} = {\n x in A => 4 - x * 3\n}',
        'c: A -> B ! {} = { x in A => x * 5 }',
        'd: A -> B ! {} = { x in A => 1 + x }',
        'e: A -> B ! {} = { x in A => 1110000 + 8 * x }',
        'f: A -> B ! {} = { x in A => 32 - x * 123 }',
        'g: A -> B ! {} = { x in A => 15 * x }',
        'h: A -> B ! {} = { x in A => 9223372036854775807 * x }',
        'i: A -> B ! {} = { x in A => 000001 + 5 * x }',
        'j: A -> B ! {} = { x in A => x * 0 }',
        'k: Area -> B ! {} = { size in Area => 9 - 2 * size }',
        'l: A -> B ! {} = { x in A => ' + '0'.repeat(1000) + '42 * x }',
    ], true);
    fixture('bad-affine', [
        'a: A -> B ! {IO} = { x in A => 3 * x }',
        'b: A -> B ! {} = { x in A => 3 * x; x => y }',
        'c: A -> B ! {} = { x in A => 1 + x * 2 * 3 }',
        'd: A -> B ! {} = { x in A => 2 * call(x) }',
        'e: A -> B ! {} = { x in A = > 1 + x }',
        'f: A -> B ! {} = { x in A => x * }',
        'g: A -> B ! {} = { x in A => 9223372036854775808 * x }',
        'h: A -> B ! {} = { x in A => 1.1 * x }',
        'i: A -> B ! {} = { x in A => 1e2 * x }',
        'j: A -> B ! {} = { x in A => 3 * y }',
        'k: A -> B ! {} = { x in B => 3 * x }',
        'l: A -> B ! {} = { _ in A => 3 * _ }',
        'm: A -> B ! {} = { true in A => 3 * true }',
        'n: (A, B) -> B ! {} = { x in A => 3 * x }',
        'o: A -> B ! {} = { x in A => x * 10.0 }',
        'p: A -> B ! {} = { x in A => ' + '9'.repeat(1000) + ' + x }',
        'q: Area -> B ! {} = { size in Area => 9 - 2 * sire }',
        'r: Area -> B ! {} = { size in Aria => 9 - 2 * size }',
    ], false);
    fixture('bad-tables', [
        'a: A -> B = { x => y }', 'b: A -> B ! {IO} = { x => y }',
        'c: A -> B ! {} = {}', 'd: A -> B ! {} = { x => }',
        'e: A -> B ! {} = { x => y z => w }', 'f: A -> B ! {} = { x => call(y) }',
        'g: A -> B ! {} = { x => { return y } }', 'h: A -> B ! {} = { x => y } extra',
        'i: A -> B ! {} = { x in A => y }', 'j: A -> B ! {} = { (x,) => y }',
        'k: A -> B ! {} = { x == y }', 'l: A -> B ! {} = { (a,b,c,d,e,f,g) => y }',
        'm: A -> B ! {} = { x => y;; z => w }',
        'o: A -> B ! {} = { x = > y }', 'p: A -> B ! {} = { x =/*gap*/> y }',
        'n: A -> B ! {} = { ' + Array(63).fill('x => y').join('; ') + ' }',
    ], false);
    fixture('bad-products', [
        'a: () -> A', 'b: (A,) -> B', 'c: (,A) -> B', 'd: (A,,B) -> C',
        'e: List() -> B', 'f: A -> List(A, B)', 'g: (A, List(B, C)) -> D',
        'h: Other(A) -> B', 'i: A -> List(A | )', 'j: List(A) -> B = body',
        'k: (A, B) -> (C,)', 'l: List((A, B), C) -> B', 'm: A -> (B | , C)',
        'n: (A, B -> C) -> D', 'o: A -> List(A)(B)', 'p: List(A) -> B ! {X,}',
        'q: ' + 'List('.repeat(64) + '(A, B)' + ')'.repeat(64) + ' -> A',
        'r = List(A)', 's = (A, B)', 't: List(A) = List(B)',
    ], false);
    fixture('rejected', [
        'A = 1 + 2', 'B = {a, {b}}', 'C = {a b}', 'D = B |', 'E = {a,,b}', 'F = {,a}',
        'x: A = {1}', 'y: A + B = 1', 'z: A = f(1)', 'm = 2 of', 'n = 2 Color',
        'p: 2 of A = a +', 'q = a + b', 'r: 2 of A = a + -2',
        'u = ->', 'v = → A.', 'w = -> A..b', 'bad = matches(x, regex"x")',
        'Loose = 1. .2', 'Ends = ..', 'Twice = 0..9 by 2 by 3', 'Step = A by',
        'Deeper = ' + '('.repeat(65) + 'A' + ')'.repeat(65),
    ], false);
    fixture('contracts', [
        'f: A -> B = body', 'g: A -> B -> C', 'h: A -> B ! E', 'i: A -> B ! {E,}',
        'j: A -> B ! {{E}}', 'k: ! {E} -> B', 'l: -> B', 'm: A ->', 'n: A → B ! {} ! {}',
        'o: (A -> B)', 'p: A -> B ! {F.}', 'q: A -> B ! {} = { x => { t = x } }',
        'r: A = B = C', 's = nested(a = 1)', 't: Text = data ! {}',
    ], false);
    fixture('partial', ['a:', 'b =', 'c: A =', 'd: = 1', 'e: A -> B ='], false);
    fixture('unclosed', ['A = (B'], null);
    fixture('unexpected', ['x: A = 1 ]'], null);
    writeFileSync(resolve(base, 'controls.ax'), 'Column\nMark\nUnused\n');
    checkStructure('containers.ax', [
        'import { Column,',
        '    Mark as Bar',
        '} from "./controls.ax"',
        'Column Screen {',
        '    Bar',
        '    Tile { Bar, Bar }',
        '    Mark',
        '    Bar Title',
        '    Bar',
        '    Later',
        '}',
        'Tile { Bar }',
        'Column Other { Bar }',
        'Later',
    ].join('\n'), ['instance Screen', 'instance Bar 1', 'instance Tile 1', 'instance Bar 1', 'instance Bar 2',
        'set Mark', 'instance Title', 'instance Bar 2', 'instance Later 1', 'set Tile', 'set Bar',
        'instance Other', 'instance Bar 1', 'set Later']);
    checkStructure('titles.ax', [
        'Column Receipt {',
        '    Label "Hello " user.name',
        '    Label "invalid " + amount',
        '    Label "Total: " amount " USD" { size: Integer }',
        '    Label Footer',
        '    Label "Price: " price',
        '}',
    ].join('\n'), ['instance Receipt', 'instance Label 1', 'instance Label 2',
        'instance Footer', 'instance Label 3']);
    checkStructure('roles.ax', [
        'now', 'target', 'now Colors.Theme', 'now Colors.Theme Actual',
        'target Colors.Theme "Ready 🐝" { Number width }', 'target Theme', 'Text "Label"',
        '"Type in quotes" "First item"', 'Type\n{ Inner }', '"target" Run', 'type "Build output"',
        'doc "Panel Fake { Foo }"', 'not', 'Integer', 'target A.B', 'A.', 'A..B Thing', 'B {} extra', '""', '"  "',
    ].join('\n'), ['set now','set target','now now','now Actual','target Ready 🐝','instance width',
        'instance Theme','instance Label','instance First item','set Type','set Inner','instance Run','set Build output']);
    checkStructure('unicode.ax', [
        '// 🌄', 'Box Page { 𐐀art, Σ, Äpfel, Équipement, 中, σ, \u{10428}art, 𐐀art }',
        '𐐀art', 'Σ', 'Äpfel', 'Équipement', '中', 'σ', '\u{10428}art',
    ].join('\r\n'), ['instance Page','instance 𐐀art 1','instance Σ 1','instance Äpfel 1','instance Équipement 1',
        'set 中','set σ','set 𐐨art','instance 𐐀art 2','set 𐐀art','set Σ','set Äpfel','set Équipement','set 中','set σ','set 𐐨art']);
    checkStructure('recovery.ax', 'Row\nPanel Page { Row {} extra\nRow }', ['set Row','instance Page','instance Row 1'], true);
    const wrong = checkStructure('fields.ax', [
        'Line { n: 0..5 }',
        'Panel Page { Line { n = 2 }, Line { n = 9 } }',
    ].join('\n'), ['set Line','instance Page','instance Line 1','instance Line 2']);
    assert.equal(wrong.items.filter(i => i.code === 'invalid-value').length, 1);
    checkStructure('tags.ax', 'Bar"data"\nBox Page { Bar }\nHeader { Other }\nBox Next { Other }',
        ['instance Page','set Bar','set Header','set Other','instance Next','set Other']);
    console.log(headsChecked + ' focused sets, states and instances matched');

    // A count prefix repeats without recursing on the host stack.
    // Do not send this stress case through the previous recursive reader.
    const long = '2 of '.repeat(24000);
    const stress = 'Long = ' + long + 'Color\nNoItem = ' + long + '\n';
    writeFileSync(resolve(base, 'long.ax'), stress);
    const result = run(base, 'long.ax');
    assert.ifError(result.error);
    assert.equal(result.status, 0);
    const report = JSON.parse(result.stdout);
    assert(report.complete);
    assert.deepEqual(report.items.filter(i => i.role === 'declaration').map(i => i.verified), [true, false]);
    const edited = parseSourceStrict({uri: pathToFileURL(resolve(base, 'long.ax')).href, text: stress});
    assert.deepEqual(expected('long.ax', edited).map(i => i.verified), [true, false]);
    // Only editor buffers may contain lone UTF-16 units or incomplete tags.
    editors(resolve(base, 'draft.ax'), '@draft\nx: (');
    editors(resolve(base, 'editing.ax'), 'x: Text = "\ud800\u{f0800}"\ny = regex"unfinished');
} finally {
    rmSync(base, { recursive: true, force: true });
}
console.log(count + ' declaration shapes, recovery and editor buffers matched' + (old ? ' with frozen Wasm' : ''));

if (repository) {
    // Read the compiler entry once. A complete project snapshot also
    // contains the declarations of every reachable source. Reuse them
    // instead of rechecking the compiler once for each imported unit.
    const files = trackedSources();
    const first = 'compiler/statements.ax';
    assert(files.includes(first));
    const indexed = new Map();
    let declarations = 0, entries = 0, verified = 0, outside = 0, parts = 0, anonymous = 0;
    for (const file of [first, ...files.filter(f => f !== first)]) {
        const path = resolve(root, file);
        const model = editors(path, readFileSync(path, 'utf8'));
        declarations += model.declarations.length;
        if (model.draft) continue;
        if (!indexed.has(file)) {
            const result = run(root, file);
            assert.ifError(result.error);
            assert([0, 1].includes(result.status), file + ': ' + result.stderr);
            const report = JSON.parse(result.stdout);
            assert(report.complete, file + ': ' + JSON.stringify(report.errors));
            const grouped = new Map([[file, []]]);
            for (const item of report.items) {
                if (item.role !== 'declaration' && item.role !== 'structure') continue;
                if (!grouped.has(item.path)) grouped.set(item.path, []);
                grouped.get(item.path).push(item);
            }
            for (const [name, items] of grouped) {
                if (indexed.has(name)) assert.deepEqual(indexed.get(name), items, name);
                else indexed.set(name, items);
            }
        }
        const heads = indexed.get(file).filter(item => item.role === 'structure');
        const desired = structures(file, model);
        assert.deepEqual(heads, desired, file + ' structure intervals');
        parts += heads.length;
        anonymous += heads.filter(h => h.ordinal !== null).length;
        const actual = indexed.get(file).filter(item => item.role === 'declaration');
        assert.deepEqual(actual, expected(file, model), file + ' declaration intervals');
        entries++;
        for (const item of actual) {
            if (item.verified) verified++;
            else outside++;
        }
    }
    console.log(files.length + ' sources, ' + declarations + ' declarations matched in both editor modes');
    console.log(parts + ' structures, including ' + anonymous + ' unnamed parts matched natively');
    console.log(entries + ' non-drafts, ' + verified + ' strict and ' + outside + ' other declaration shapes matched natively');
}
