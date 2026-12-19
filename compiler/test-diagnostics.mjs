// Compare the real CLI (optionally frozen), Axiom CLI, standalone
// editor adapters and portable command on exactly the same file texts.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { createAxiom } from './wasm-host.mjs';
import { checkBuffers } from '../out/src/syntax.js';
import { check } from '../out/web/core.js';

const [binary, cli, seed, scratch] = process.argv.slice(2);
assert(binary && cli && seed && scratch, 'usage: node compiler/test-diagnostics.mjs AXIOMC AXIOM MODULE SCRATCH');
const folder = mkdtempSync(join(realpathSync(scratch), 'axiom-diagnostics-'));
const group = pathToFileURL(folder).href;
const module = await createAxiom(readFileSync(seed));
const ax = [resolve(binary)];
if (process.env.AXIOM_RUNNER) ax.unshift(process.env.AXIOM_RUNNER);
const component = 'import { Button, Column, Flag } from "axiom:ui"\n';
const toggle = component + 'dark: Flag = off\n';
const state = 'Flag = {on, off}\ndark: Flag = on\n';
const custom = 'import { Event } from "axiom:render"\n' + state;
const cases = [
    'x = find("abc", regex"b")',
    'x = find(unknown, regex"b")',
    'x: Bool = find("abc", regex"b")',
    'x: {true} = matches("hello", regex"hello")',
    'x: {false} = matches("a", regex"a")',
    'x: {true} = matches("ab", regex"^a[bc]+$")',
    'x: {true} = find("a9b", regex"[0-9]+")',
    'x = test(unknown, regex"abc|xyz")',
    'x = test(regex"^a.+$")',
    'x = test(regex"[^a]*")',
    'x = find("z", regex"")',
    'x = matches("🐝", regex".")',
    'x = matches("a", regex"' + 'a'.repeat(128) + '")',
    ...['on', 'typo', 'Missing.X', 'dark', 'on + dark', 'dark - step', 'a / b * dark', '2 + dark', 'on\ndark = off'].map(rhs =>
        toggle + 'Button Key { press { dark = ' + rhs + ' } }'),
    toggle + 'Button Key { press { dark = on }\npress { dark = off } }',
    toggle + 'Button Key { press { dark = on } }\nButton Key',
    toggle + 'Button Key { press { dark: Text = on } }',
    toggle + 'Column Wrap { Button { press { dark = on } } }',
    toggle + 'Column Wrap { Button { press { dark = on } } }\nColumn Wrap',
    toggle + 'Column Wrap { Button Key { press { dark = on } } }\nColumn Wrap',
    toggle + 'Button "Dunkel ☀" { press { dark = on } }',
    toggle + 'Button Key { press { unknown = on } }',
    toggle + 'Button Key { press { dark = on } }\ndark: Flag = off',
    toggle + 'Button Key { press { dark = on } }\nimport { on } from "./gone.ax"',
    toggle + 'Button Key { press { dark = on } }\nimport { on } from "./draft.ax"',
    component + 'Button Key { press { dark = on } }',
    component + 'Button Key { press { dark = on } }\ndark: Flag = off',
    toggle + 'Button Key { hover { dark = off } }',
    custom + 'Control { press: Event }\nControl Key { press { dark = off } }',
    custom + 'Control { press: Event\npress: Event }\nControl Key { press { dark = off } }',
    custom + 'Control { press: Event = flag\nflag: Flag }\nControl Key { press { dark = off } }',
    custom + 'Control { press: Event }\nControl Key { press { dark = off } }\nControl',
    state + 'Control { press: Text }\nControl Key { press { dark = on } }',
    state + 'Control { press: Event }\nControl Key { press { dark = on } }',
    state + 'import { Key as Control } from "./types.ax"\nControl Panel { press { dark = off } }',
    state + 'import * as UI from "./types.ax"\nUI.Key Panel { press { dark = on } }',
    state + 'import * as UI from "./types.ax"\nUI.Missing Panel { press { dark = on } }',
    state + 'namespace N { Key { press: Event } }\nN.Key Panel { press { dark = on } }',
    state + 'Missing Panel { press { dark = off } }',
    state + 'Key { press { dark = off } }',
    'namespace Outer { A { x = 1 } }\nnamespace Outer { A { x = 2 } }',
    'namespace N { A { x = 1 } }\nnamespace N { A { x = 2 } }\nuses N.A.x',
    'namespace N { A }\nnamespace N { B }\nuses N.A',
    'namespace N { A { x = 1 } }\nnamespace M { A { x = 2 } }',
    'T { name: Text }\nT one { name = 1 }\nT one { name = 2 }',
    'Unknown Example { x = missing }',
    'A\nA\nA Example',
    'Empty\nEmpty x { arbitrary = 42 }',
    'Methods { f: Text -> Text ! {} }\nMethods x { arbitrary = 42 }',
    'T { name: Text }\nT thing { typo = 2 }',
    'T { name = "default" }\nT thing { typo = 2 }',
    'T { name = "default" }\nT thing { name = 2 }',
    'T { name = "default" }\nT thing { typo: Integer = 2 }',
    'T { name: Text\nname: Bool }\nT thing { name = 2 }',
    'T { name: Text\nf: Text -> Text ! {} }\nT thing { f = 42 }',
    'T { name: Text }\nT thing { name = 2 }',
    'T { name: Text }\nT thing { name = 2 }\nT thing',
    'Panel\nLine { n: 0..5 }\nPanel Page { Line { n = 5 }\nLine { n = 8 } }',
    'T { f: Text }\nnow T { f = 3 }',
    'namespace M { T { x: Bool } }\nM.T thing { x = 42 }',
    'import * as UI from "axiom:ui"\nUI.Button Key { tone = wrong }',
    'import { Button as Control } from "axiom:ui"\nControl Key { tone = accent }',
    'import { Button as Control } from "axiom:ui"\nControl Key { tone = "wrong" }',
    'import { Button } from "axiom:ui"\nButton Key { foo = 1 }',
    'import { Key } from "./draft.ax"\nKey A { text = "ok" }',
    'import { Key } from "./types.ax"\nKey A { name = 7 }',
    'import { Key } from "./types.ax"\nKey A { value = 7 }',
    'T { val: Bool }\nU { val: Bool }\nT x\nU y\npet: T = y',
    'T { val: Bool }\nT x\npet: T = x',
    'T { val: Bool }\nT x\nT y { val = x }',
    'T { val: Bool }\nT x\nT y { val = -> x }',
    'T { val: Text }\nT x { val = missing }',
    'T { val: Text }\nT x { val = 1\nval = 2 }',
    'import { Button } from "axiom:ui"\nButton Key { tone = ghost }',
    'x = 1\nx = 2', 'x = 1.0\nx = 1', 'x = -0\nx = 0', 'x = true\nx = "true"',
    'x = "abc"\nx = \'abc\'', 'x = "abc"\nx = "xyz"', 'x = null\nx = 1',
    'x = 1\nx = 2\nx = undeclared', 'x = undeclared\nx = 1\nx = 2',
    'x = 1\nx = undeclared\nx = 2', 'T\nT\nuses T',
    'namespace A { x = 1\nx = 2 }\nnamespace B { x = 1 }',
    'project P { A }\nproject P { B }',
    'x: Text = 3', 'x: Integer = 1.5', 'x: Natural = -1', 'x: Bool = "true"',
    'x: Bool = unknown', 'x: Unknown = 1', 'x = Missing',
    'x = 2\ny: Bool = -> x', 'x = 2\ny: Bool = x',
    'Size = 1..4\ns: Size = 7', 'T = {a,b}\nv: T = a', 'T = {a,b}\nv: T = c',
    'T = {a,b}\nv: T = "c"', 'T = {a,b}\nv: T = -> missing',
    'uses Missing\n(', 'uses Missing\n]', 'x = "a\nuses Unknown', 'doc "quote\nuses Unknown',
    'uses Missing\n/*', 'uses Missing\n{([)] ]', 'import { X } from "./missing.ax',
    'import { Key } from "./draft.ax"\nKey = 1\nKey = 2\nuses Key',
    'Key = 2\nimport { Key } from "./draft.ax"\nKey = 1\nuses Key',
    'import { Item } from "./other.ax"\nuses Item',
    'import { Other as Item } from "./other.ax"\nuses Item',
    'import { T } from "./other.ax"\nx: T = a',
    'import { T } from "./other.ax"\nx: T = "c"',
    // Unassigned signatures in lexical scope, forward references,
    // argument contexts and the distinction between effects and a body.
    'store: Source -> Target ! {Missing.Effect}',
    'f: Text -> Text',
    'A\nA\nf: A -> A ! {A}',
    'f: Missing -> Later ! {Control}\nLater\nControl',
    'namespace Service { send: (Name, User.Id) -> Result ! {Post, Log} }\nName\nUser { Id }\nResult\nPost\nLog',
    'f: (Left, Right) -> Wrong ! {Extra}',
    'f: Text -> Text ! {}',
    'f: Text -> Text ! {}\nf: Text -> Text ! {}',
    'f: (Text, Text) -> Text ! {}\nx = f(unknown,missing)',
    'f: Text -> Text ! {}\nx: Absent = f(missing)',
    'f: Text -> Text ! {}\nx = f(1, a.b)',
    'T = {a, b}\nf: T -> T ! {}\nanswer = f(a)',
    'T = {a, b}\nf: T -> T ! {}\nanswer = f(a)\nanswer = f(a)',
    'T = {a,b}\nf: T -> T ! {}\nanswer = f(a + 1)',
    'T = {a,b}\nf: T -> T ! {}\nanswer = f(z)',
    'T = {a,b}\nf: T -> T ! {}\nanswer = f(a, b)',
    'size: Missing = X.Y',
    'import { Item } from "./draft.ax"\nx: Item = Alpha . Beta',
    'import { Item } from "./draft.ax"\nf: Item -> Item ! {Item}',
    'import { Item } from "./other.ax"\nf: Item -> T ! {}',
    'import View from "./missing.jsx"\nshowView: Text -> View ! {}',
    'import View from "./missing.jsx"\nshowView: Text -> View.Part ! {}',
    'import Guide from "./missing.md"\nshowView: Text -> Guide ! {}',
    'f: (Text, Text) -> Text ! {}\nx = f("a,b", "c")',
    'f: (Text, Text) -> Text ! {}\nx = f(-1, 2)',
    'f: (A, B) -> Text ! {X.Y}\nA\nB',
    'f: 𐐀 -> 𐐀.Missing ! {É}',
    'f: (\n A,\n B\n) -> C ! {X,\n Y}',
    'x = Unknown(a)\ny = Other.Work(b)',
    'f: Text -> Text ! {}\nx = f(1)\nx = f(unknown)',
];
const files = new Map([['other.ax', 'Item\nT = {a,b}\n'], ['draft.ax', '@draft\nKey']]);
files.set('types.ax', 'import { Event } from "axiom:render"\nKey { press: Event\nname: Text }\n');
const dependencies = files.size;
for (const [i, text] of cases.entries()) files.set('sample' + i + '.ax', '// 🐝 Ä\n' + text + '\n');
const entries = [...files.keys()];
const uri = p => pathToFileURL(join(folder, p)).href;
const sources = [...files].map(([name, text]) => ({ text, uri: uri(name), group }));

function run([command, ...args], cwd, code) {
    const result = spawnSync(command, args, { cwd, encoding: 'utf8', maxBuffer: 16 << 20 });
    assert.ifError(result.error);
    assert.equal(result.status, code, result.stderr + result.stdout.slice(-300));
    return JSON.parse(result.stdout);
}
const clean = items => items.map(({start, end, code, severity, message}) =>
    JSON.stringify([start, end, code, severity, message])).sort();
try {
    for (const [name, text] of files) writeFileSync(join(folder, name), text, {flag:'wx'});
    const expected = run([resolve(cli), 'check', '.', '--json'], folder, 1);
    const native = run([...ax, 'check', '--json', folder, ...entries], folder, 1);
    assert.deepEqual(expected.errors, []);
    assert.deepEqual(native.errors, []);
    assert(native.complete);
    assert.equal(native.requiresAnalysis, false);
    assert.deepEqual(module.check(files, entries), { status: 1, ...native });
    for (const [i, text] of cases.entries()) {
        const name = 'sample' + i + '.ax';
        const file = sources[i + dependencies];
        const own = clean(expected.findings.filter(f => f.uri === file.uri));
        const actual = native.findings.filter(f => f.path === name);
        assert.deepEqual(clean(actual), own, 'native ' + text);
        const result = checkBuffers([file, ...sources.slice(0, dependencies)]);
        assert(result, 'unexpected fallback ' + text);
        assert.deepEqual(clean(result.get(file.uri)), own, 'extension ' + text);
        assert.deepEqual(clean(check(file.uri, file.text, sources.slice(0, dependencies))), own, 'page ' + text);
    }
    console.log(cases.length + ' complete diagnostic cases matched without either Rust editor module');
} finally {
    rmSync(folder, { recursive: true, force: true });
}
