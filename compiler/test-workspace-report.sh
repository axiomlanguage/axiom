#!/usr/bin/env bash
# Compare the two public workspace reports with the same input files.
# Node strings count UTF-16 code units. Buffer.byteLength counts UTF-8 bytes.
set -euo pipefail
if [[ $# != 2 || ! -d $2 ]]; then
    echo "usage: $0 compiler scratch-directory" >&2
    exit 2
fi
d=$(mktemp -d "$2/axiom-workspace-report.XXXXXXXX")
export TMPDIR="$d"
node --input-type=module - "$1" "$d" <<'JS'
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdirSync, symlinkSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

const [compiler, scratch] = process.argv.slice(2);
const runner = process.env.AXIOM_RUNNER;
let calls = 0;

function run(status, ...args) {
    const command = [compiler, 'workspace', ...args];
    if (runner) command.unshift(runner);
    const result = spawnSync(command[0], command.slice(1));
    if (result.error) throw result.error;
    const output = new TextDecoder('utf-8', { fatal: true }).decode(result.stdout);
    assert.equal(result.status, status, [command.join(' '), result.stderr, output].join('\n'));
    ++calls;
    return output;
}

function fixture(name, files) {
    const root = join(scratch, name);
    mkdirSync(root);
    for (const [file, text] of Object.entries(files)) writeFileSync(join(root, file), text, { flag: 'wx' });
    return root;
}

function report(status, root, ...entries) {
    const result = JSON.parse(run(status, '--json', root, ...entries));
    assert.equal(result.version, 1);
    assert.ok(Array.isArray(result.findings));
    assert.ok(Array.isArray(result.errors));
    return result;
}

// Specify expected findings in traversal order. Derive both positions
// from the marked source fragment independently of the compiler.
function check(name, files, entries, counts, expected, converted = {}) {
    const root = fixture(name, files);
    const summary = { indexed: 1, opaque: 0, missing: 0, bindings: 0,
        checked: 0, open: 0, invalid: 0, settingsErrors: 0, ...counts };
    const status = summary.invalid || summary.settingsErrors ? 1 : 0;
    const result = report(status, root, ...entries);
    assert.equal(result.complete, true, name);
    assert.deepEqual(result.errors, [], name);
    assert.deepEqual(result.summary, summary, name);
    let text = '';
    const findings = expected.map(([path, token, code, message, severity = 'error', source = 'original', label = message]) => {
        const input = source === 'converted' ? converted[path] : files[path];
        const start = input.indexOf(token);
        assert.ok(start >= 0, name + ' missing token ' + token);
        const byte = Buffer.byteLength(input.slice(0, start));
        text += path + ':' + byte + '  ' + code;
        if (label) text += ' ' + label.replace(/[\x00-\x1f\x7f]/g, '?');
        text += '\n';
        return { path, start, end: start + token.length, source, code, message, severity };
    });
    assert.deepEqual(result.findings, findings, name);
    const { indexed, opaque, missing, bindings, checked, open, invalid, settingsErrors } = summary;
    text += 'workspace: indexed ' + indexed + ', opaque ' + opaque + ', missing ' + missing + ', bindings ' + bindings + '\n';
    text += 'scalar values checked ' + checked + ', open findings ' + open + ', invalid values ' + invalid + '\n';
    if (files['axiom.axiom'] || files['axiom.ax']) text += 'settings errors ' + settingsErrors + '\n';
    assert.equal(run(status, root, ...entries), text, name);
}

check('valid', {
    'first.ax': 'amount: Natural = 4\n',
    'weights.ax': 'Dist pick {\n    first: Probability = 0.25\n    next: Probability = 0.75\n}\n',
}, ['first.ax', 'weights.ax', './first.ax'], { indexed: 2, checked: 3 }, []);

check('opaque', {
    'app.ax': 'import Guide from "./guide.md"\n',
    'guide.md': ']',
    'draft.ax': '@draft\n[wrong\n',
}, ['app.ax', 'draft.ax'], { opaque: 2, bindings: 1 }, []);

// More spans than simultaneous record handles. Each scan must release
// the previous span before advancing. Include a name across a UTF-16 block.
check('documentation', {
    'main.ax': 'Here\ndoc markdown"""🐝 ' + '$Here '.repeat(33000) + '$Å.𐐀²!"""\nuses Here\n',
}, ['main.ax'], { open: 1 }, [
    ['main.ax', 'Å.𐐀²', 'missing-reference', 'Missing reference: Å.𐐀²', 'information', 'original', 'Å'],
]);

const odd = 'bad 🐝"file.ax';
check('values', {
    [odd]: '// Über 🐝\nCard { title: Text }\nCard order { wrong = "hello" }\nchoice: Natural = "Ä🐝"   // keep\n',
}, [odd], { invalid: 2 }, [
    [odd, 'wrong', 'unknown-field', 'wrong'],
    [odd, '"Ä🐝"', 'invalid-value', 'choice'],
]);

check('weights', {
    'weights.ax': '// β🐝\nDist draw { first: Probability = 1.025 }\nDist next { second: Probability = 0.5 }\n',
}, ['weights.ax'], { invalid: 2 }, [
    ['weights.ax', '1.025', 'distribution-probability', ''],
    ['weights.ax', 'next', 'distribution-total', ''],
]);

const comment = '// The shop takes an order and gives it to the kitchen.';
check('settings', {
    'axiom.axiom': '// 🐝\nAxiom {\n    surface = tabs\n    colour = red\n    files = regex"[a-z]+[.]ax"\n    names { value = camelCase }\n    language = de\n}\n',
    'Wrong.ax': comment + '\nWrongValue: Natural = 2\n',
}, ['Wrong.ax'], { checked: 1, open: 2, settingsErrors: 3 }, [
    ['axiom.axiom', 'tabs', 'settings-value', 'surface expected braces indent lines compact'],
    ['axiom.axiom', 'colour', 'settings-unknown', 'colour', 'information'],
    ['Wrong.ax', '', 'file-name', 'does not match the folder rule'],
    ['Wrong.ax', 'WrongValue', 'name-case', 'value WrongValue expected camelCase'],
    ['Wrong.ax', comment, 'language', 'this reads as English; the folder is written in German (`language = de`)',
        'warning', 'original', 'reads as en, expected de'],
]);

const sign = '"a\\"b\\\\c"';
const key = '"odd\tkey\u001f"';
check('escaping', {
    'axiom.ax': 'Axiom {\n signs { ' + sign + ' = unknown }\n ' + key + ' = red\n}\n',
    'good.ax': 'x: Natural = 42\n',
}, ['good.ax'], { checked: 1, open: 1, settingsErrors: 1 }, [
    ['axiom.ax', key, 'settings-unknown', key, 'information'],
    ['axiom.ax', sign, 'settings-value', 'signs unknown sign ' + sign],
]);

// One scope controls navigation and scalar checking. Children of an
// imported alias and a local shadow have distinct sets of legal values.
const names = fixture('definitions', {
    'a.ax': 'import { G as Alias } from "./b.ax"\nouter: Alias.Color = red\nuses Alias.slot\nBlock { Alias { Color = {blue} }; inner: Alias.Color = blue; uses Alias.slot }\n',
    'b.ax': '// 🐝\nG { Color = {red}; slot }\n',
});
const links = JSON.parse(run(0, '--definitions', names, 'a.ax'));
assert.equal(links.complete, true);
assert.equal(links.summary.checked, 2);
assert.equal(links.summary.open, 1);
assert.deepEqual(links.items.filter(r => r.targets).map(r => r.targets), [
    [{ path: 'b.ax', start: '// 🐝\nG { Color = {red}; '.length,
        end: '// 🐝\nG { Color = {red}; slot'.length, source: 'original' }],
    [],
]);
assert.deepEqual(links.items.filter(r => r.code), report(0, names, 'a.ax').findings);
const wordLinks = fixture('converted-links', {
    'axiom.ax': 'Axiom { notation = en }\n', 'basic.ax': 'B = 1 through 4\nuses B\n',
});
const wordSite = { path: 'basic.ax', start: 0, end: 1, source: 'original' };
const beforeUse = 'B = 1 through 4\nuses '.length;
assert.deepEqual(JSON.parse(run(0, '--definitions', wordLinks, 'basic.ax')).items, [{
    ...wordSite, start: beforeUse, end: beforeUse + 1, role: 'use', targets: [wordSite],
}]);
const incomplete = JSON.parse(run(66, '--definitions', names, 'a.ax', 'missing.ax'));
assert.equal(incomplete.complete, false);
assert.equal(incomplete.errors[0].code, 'cannot-read-entry');
assert.equal(incomplete.items.filter(r => r.targets).length, 2);

// The operator name is checked before conversion. Its neighbour is
// checked after conversion, which moves the emoji across the cached
// boundary at byte 4096. Reusing that checkpoint gives a wrong span.
const original = 'Range = 1 through 4\n//'.padEnd(4097) + '🐝\nplus: Natural = 1\nnumber: Range = 7\n';
check('conversion', {
    'axiom.ax': 'Axiom { notation = en }\n',
    'main.ax': original,
}, ['main.ax'], { checked: 1, invalid: 1, settingsErrors: 1 }, [
    ['main.ax', 'plus', 'notation-word', 'an operator word cannot be used as a name'],
    ['main.ax', '7', 'invalid-value', 'number'],
]);

// Two wide aliases require a pair of spill cells after the sentinels.
// Next file and earlier row must still be navigable after both conversions.
for (const length of [1, 2046, 2047, 2048, 4097]) {
    const alias = 'ü'.repeat(Math.floor(length / 2)) + 'z'.repeat(length % 2);
    check('width-' + length, {
        'axiom.ax': 'Axiom { signs { ".." = "' + alias + '" } }\n',
        'main.ax': '// 🐝\nA = 1 ' + alias + ' 2\nB = 3 ' + alias + ' 4\nvalue: B = 8\n',
        'other.ax': 'C = 1 ' + alias + ' 2\nextra: C = 9\n',
    }, ['main.ax', 'other.ax'], { indexed: 2, invalid: 2 }, [
        ['main.ax', '8', 'invalid-value', 'value'],
        ['other.ax', '9', 'invalid-value', 'extra'],
    ]);
}

check('unsupported', {
    'client.ax': '// 🍀\nimport { Api as Alias } from "package"\n',
}, ['client.ax'], { open: 1, bindings: 1 }, [
    ['client.ax', 'package', 'unsupported-import',
        'Use a relative .axiom, .ax, .pseudo, .md, .mdx or .jsx file path (or the old .nao); package and URL imports are not supported.',
        'information', 'original', 'Alias from "package"'],
]);

// Place a four-byte scalar across the 4096-byte cache boundary, at
// each possible split. The same offsets have different unit totals
// in consecutive files, so the cache must be reset for each file.
const files = {}, markers = [];
for (const split of [1, 2, 3]) {
    const name = 'split' + split + '.ax';
    const prefix = '// ' + 'é'.repeat(split);
    const padding = ' '.repeat(4096 - split - Buffer.byteLength(prefix));
    files[name] = prefix + padding + '🐝\nanswer: Natural = "Δ🐝"\n';
    markers.push([name, '"Δ🐝"', 'invalid-value', 'answer']);
}
check('splits', files, Object.keys(files), { indexed: 3, invalid: 3 }, markers);

// The final byte of an exact-fit workspace belongs to the token.
const suffix = '🐝\nlast: Natural = "🐝"';
const long = '//' + ' '.repeat(1939996 - 2 - Buffer.byteLength(suffix)) + suffix;
check('last-block', { 'long.ax': long }, ['long.ax'], { invalid: 1 }, [
    ['long.ax', '"🐝"', 'invalid-value', 'last'],
]);

// Quoted examples are inert. Report each real todo once, including a
// function whose signature and implementation are separate statements.
check('open', {
    'open.ax': 'todo "first"\ncomponent C { doc "todo inside text" }\n',
    'split.ax': 'f: Text -> Text ! {}\nf(s) = todo "body"\n',
    'config.ax': 'project Sample { config demo { selection: Text } }\nRecord { field: Text }\n',
}, ['open.ax', 'split.ax', 'config.ax'], { indexed: 3, open: 3 }, [
    ['open.ax', 'todo', 'open-description', 'Description is still open.', 'information'],
    ['split.ax', 'todo', 'open-description', 'Function body is still open.', 'information'],
    ['config.ax', 'selection', 'open-configuration', 'Configuration is not evaluated: unassigned value.', 'information'],
]);

// Missing explicit entries are fatal, even after a checked entry.
const absent = 'not "here".ax';
const root = fixture('errors', {
    'good.ax': 'value: Natural = 4\n',
    'bad.ax': Buffer.from([47, 47, 32, 0xc0, 0x80, 10]),
    'nul.ax': 'x\0y\n',
    'app.ax': 'import { T } from "./dependency.ax"\n',
    'dependency.ax': '// 🐝\n[}\n',
    'outside.ax': 'import { T } from "../outside.ax"\n',
});
const missing = report(66, root, 'good.ax', absent);
assert.equal(missing.complete, false);
assert.deepEqual(missing.errors.map(e => [e.code, e.path]), [['cannot-read-entry', absent]]);
assert.equal(missing.summary.checked, 1);
assert.equal(missing.summary.missing, 1);
assert.ok(run(66, root, 'good.ax', absent).startsWith('cannot-read-entry ' + absent + '\n'));

function interrupted(status, base, entry) {
    const result = report(status, base, entry);
    assert.equal(result.complete, false, entry);
    assert.ok(result.errors.some(e => typeof e.code === 'string' && e.code.length > 0), entry);
    return result;
}
run(2, '--json');
run(2, '--json', root);
for (const path of ['../outside.ax', '/absolute.ax', 'text.md', 'outside.ax']) interrupted(2, root, path);
for (const path of ['bad.ax', 'nul.ax', 'app.ax']) interrupted(1, root, path);

// Check the cancelled prefix even if the final target is available.
mkdirSync(join(root, 'here'));
symlinkSync('here', join(root, 'alias'));
for (const prefix of ['gone', 'alias', 'good.ax', 'here/missing']) {
    const path = prefix + '/../good.ax';
    assert.equal(interrupted(2, root, path).errors[0].code, 'io');
    writeFileSync(join(root, 'use.ax'), 'import { value } from "./' + path + '"\n');
    assert.equal(interrupted(2, root, 'use.ax').errors[0].code, 'io');
}
assert.equal(report(0, root, 'here/../good.ax').summary.checked, 1);
for (const clause of [
    'import {} from "./gone/../good.ax"',
    'from "./gone/../" import { "good.ax": { value } }',
    'import { value from "good.ax" } from "./gone/../"',
]) {
    writeFileSync(join(root, 'use.ax'), clause + '\n');
    assert.equal(interrupted(2, root, 'use.ax').errors[0].code, 'io');
}
// Incomplete syntax cannot trigger a directory lookup.
writeFileSync(join(root, 'use.ax'), 'from "./gone/../" import { "good.ax": { value as } }\n');
assert.deepEqual(report(0, root, 'use.ax').findings.map(f => f.code), ['open-import']);

const wordError = fixture('converted-error', {
    'axiom.ax': 'Axiom { notation = en }\n', 'app.ax': 'Range = 1 through 4\n]\n',
});
const failed = interrupted(1, wordError, 'app.ax');
assert.equal(failed.errors[0].byte, Buffer.byteLength('Range = 1 through 4\n'));
assert.equal(failed.errors[0].source, 'original');
assert.equal(interrupted(1, root, 'app.ax').errors[0].source, 'original');

check('operator-space', {
    'axiom.ax': 'Axiom { notation = en }\n', 'app.ax': 'plus\u00a0: Natural = 1\n',
}, ['app.ax'], { checked: 1, settingsErrors: 1 }, [
    ['app.ax', 'plus', 'notation-word', 'an operator word cannot be used as a name'],
]);

// An interruption must close the JSON even after a previous finding.
const broken = fixture('interrupted', { 'axiom.ax': 'Axiom { colour = red }\n', 'bad.ax': '/*' });
assert.deepEqual(interrupted(1, broken, 'bad.ax').findings.map(f => f.code), ['settings-unknown']);

// The first duplicate occupies the final fixed row. Its sibling,
// another scope and all subsequent files live alongside the input.
const filler = n => 'x\n'.repeat(n);
const prefix = filler(6058) + 'namespace N { dup = 1\n';
const crossed = prefix + 'dup = 2 }\nnamespace After { v = 1 }\nuses N.dup\n';
const uses = 'import { N, After } from "./a.ax"\nuses N.dup\nuses After.v\n';
const boundary = fixture('record-boundary', { 'a.ax': crossed, 'b.ax': uses });
for (const order of [['a.ax','b.ax'],['b.ax','a.ax']]) {
    const result = JSON.parse(run(0, '--definitions', boundary, ...order));
    assert.equal(result.complete, true);
    const refs = result.items.filter(r => r.role === 'use');
    assert.equal(refs.length, 3);
    for (const ref of refs) {
        const text = ref.path === 'a.ax' ? crossed : uses;
        const name = text.slice(ref.start, ref.end);
        assert(['N.dup', 'After.v'].includes(name));
        const offsets = name === 'After.v' ? [crossed.indexOf('v =')] :
            [prefix.indexOf('dup'), prefix.length];
        assert.deepEqual(ref.targets.map(t => [t.path, t.start]), offsets.map(n => ['a.ax', n]));
    }
}

// The parent is in the fixed table, the block and its members are in
// the lower-addressed reserve. A local hit and a lexical ascent both
// need a valid parent link. One real miss must still be reported.
const scoped = 'Outside\n' + filler(6059) +
    'namespace Nested {\n Local\n uses Local\n uses Outside\n uses Missing\n}\n';
const nested = fixture('scope-crossing', { 'nested.ax': scoped });
const indexed = JSON.parse(run(0, '--definitions', nested, 'nested.ax'));
assert.deepEqual(indexed.items.filter(i => i.role === 'use').map(i =>
    [scoped.slice(i.start, i.end), i.targets.map(t => t.start)]),
    [['Local', [scoped.indexOf('Local')]], ['Outside', [0]], ['Missing', []]]);
assert.deepEqual(indexed.items.filter(i => i.code).map(i => i.message), ['Missing reference: Missing']);

// A file ending exactly at the boundary must not jump to the next
// file's root. An implicit settings snapshot can be requested later.
const fullFile = fixture('fixed-end', {
    'a.ax': filler(6060), 'b.ax': 'test: Natural = "bad"\n',
});
const fixed = report(1, fullFile, 'a.ax', 'b.ax');
assert.equal(fixed.complete, true);
assert.deepEqual(fixed.findings.map(f => [f.path, f.start, f.code]), [['b.ax', 16, 'invalid-value']]);
const reused = fixture('reused-settings', {
    'axiom.ax': 'Axiom { surface = braces }\n',
    'root.ax': filler(6060) + 'import { Axiom } from "./axiom.ax"\nuses Axiom.surface\n',
});
const late = JSON.parse(run(0, '--definitions', reused, 'root.ax'));
assert.equal(late.complete, true);
assert.deepEqual(late.items.find(i => i.role === 'use').targets.map(t => t.path), ['axiom.ax']);

// With one extra record, exactly eight cells are available after the
// sentinels. A further byte must stop before an out-of-range write.
const extra = filler(6061) + '//';
const room = extra.padEnd(1939996 - 8, ' ');
const exact = fixture('record-room', { 'fits.ax': room, 'over.ax': room + ' ' });
assert.equal(report(0, exact, 'fits.ax').complete, true);
assert.equal(interrupted(1, exact, 'over.ax').errors[0].code, 'index-full');

// Multiple occurrences of one key share a slot. Keep one slot vacant
// so absent names still terminate after a full cycle of linear probing.
const distinct = Array.from({ length: 12006 }, (_, i) => 'item' + i + '\n').join('');
const many = fixture('record-names', {
    'fits.ax': distinct + 'item0\nuses missing\n',
    'over.ax': distinct + 'another\n',
});
const edge = report(0, many, 'fits.ax');
assert.equal(edge.complete, true);
assert.deepEqual(edge.findings.map(f => f.code), ['missing-reference']);
assert.equal(interrupted(1, many, 'over.ax').errors[0].code, 'workspace-limit');

console.log(calls + ' workspace report checks passed in ' + scratch);
JS
