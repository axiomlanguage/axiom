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
