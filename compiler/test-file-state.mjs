// Check trusted UI examples and generated test pages without a browser or installed packages.
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { runInNewContext } from 'node:vm';

const [compiler, oracle] = process.argv.slice(2);
assert(compiler, 'usage: node compiler/test-file-state.mjs AXIOMC [AXIOM]');
const root = fileURLToPath(new URL('../', import.meta.url));
const program = readFileSync(new URL('../lib/ui-script.axiom', import.meta.url), 'utf8')
    .match(/Program = """\n([\s\S]*?)\n    """/)[1].replace(/^    /gm, '');
const native = [resolve(compiler), 'render', '--project'];
if (process.env.AXIOM_RUNNER) native.unshift(process.env.AXIOM_RUNNER);

function render(name) {
    const file = 'examples/ui/' + name + '.axiom';
    const html = execFileSync(native[0], [...native.slice(1), root, file], { cwd: root });
    if (oracle) {
        const expected = execFileSync(resolve(oracle), ['render', file], { cwd: root });
        assert(html.equals(expected), file + ' differs from axiom render');
    }
    const { initial, data } = unpack(html);
    return controls(initial, data);
}

function unpack(html) {
    const [, initial, script] = html.toString().match(/<body>([\s\S]*?)\n<script>([\s\S]*?)<\/script><\/body><\/html>\s*$/);
    const raw = script.match(/\bconst page = (.+);/)[1];
    assert(!raw.includes('<'));
    assert.equal(script, program.replace('$value', () => raw));
    return { initial, data: JSON.parse(raw) };
}

// Each example draws one root before its script. Only invoke the checked-in
// program. Rendered data enters as parsed JSON and is never evaluated as code.
function controls(initial, data) {
    let html = initial;
    const listeners = new Map();
    const document = {
        currentScript: {
            previousSibling: { remove() { html = ''; } },
            before(content) {
                assert.equal(html, '');
                html = content.text;
                document.activeElement = null;
            },
        },
        createElement(tag) {
            assert.equal(tag, 'template');
            return { set innerHTML(text) { this.content = { text, childNodes: [text] }; } };
        },
        addEventListener(kind, handler) { listeners.set(kind, handler); },
        querySelectorAll(selector) {
            assert.equal(selector, '[data-ax-edit]');
            return [...html.matchAll(/data-ax-edit="([^"]+)"/g)].map(([, path]) => ({
                getAttribute: key => key === 'data-ax-edit' ? path : null,
                focus() { document.activeElement = this; },
                setSelectionRange(a, b) { this.caret = [a, b]; },
            }));
        },
    };
    const console = { warn(...args) { assert.fail(args.join(' ')); } };
    runInNewContext(program.replace('$value', 'data'), { document, data, console }, { timeout: 1000 });

    function fire(path, value) {
        const edit = value !== undefined;
        const key = edit ? 'data-ax-edit' : 'data-ax-press';
        assert(html.includes(key + '="' + path.replaceAll('&', '&amp;') + '"'), 'missing control ' + path);
        const target = {
            value, selectionStart: 1, selectionEnd: 3,
            getAttribute: name => name === key ? path : null,
            closest: selector => selector === '[' + key + ']' ? target : null,
        };
        document.activeElement = target;
        let cancelled = false;
        listeners.get(edit ? 'input' : 'click')({ target, preventDefault() { cancelled = true; } });
        assert.equal(cancelled, !edit);
        if (edit) assert.deepEqual(document.activeElement.caret, [1, 3]);
        assert(!/[\ue000-\ue003]/.test(html));
    }
    return {
        fire,
        has(...texts) { for (const text of texts) assert(html.includes(text), 'expected ' + text); },
        once(text) { assert.equal(html.split(text).length, 2, 'expected exactly one ' + text); },
        reset() { assert.equal(html, initial); },
    };
}

const steps = render('steps');
steps.has('Now: Pay', 'A short way.');
for (const step of ['Plan', 'Done', 'Pay']) {
    steps.fire('Checkout.Way.' + step);
    steps.once('ax-border-accent');
    steps.has('Now: ' + step, 'ax-fill-raised ax-border-accent ax-stroke-thick ax-radius-md ax-pad-sm" data-ax-press="Checkout.Way.' + step + '"');
}
steps.reset();

const plans = render('plans');
plans.has('Chosen: Premium Plan');
for (const plan of ['Business Plan', 'Basic Plan', 'Premium Plan']) {
    plans.fire('Plans.Plan selection.' + plan);
    plans.once('ax-fill-accent');
    plans.has('Chosen: ' + plan, 'data-ax-press="Plans.Plan selection.' + plan + '"><div class="ax-box ax-extent-md ax-fill-none ax-border-accent');
}
plans.reset();

const settings = render('settings');
settings.has('Dark is off, done is off.', 'You see Code.');
settings.fire('Settings.Name', 'Zoë <&"> $dark');
const escaped = 'Zoë &lt;&amp;&quot;&gt; $dark';
settings.has('Hello ' + escaped, 'value="' + escaped + '"');
settings.fire('Settings.Dark look');
settings.has('Dark is on, done is off.', 'role="switch" checked=""');
settings.fire('Settings.Done');
settings.has('Dark is on, done is on.', 'type="checkbox" checked=""');
for (const tab of ['Preview', 'Notes', 'Code']) {
    settings.fire('Settings.Views.' + tab);
    settings.once('aria-selected="true"');
    settings.has('You see ' + tab + '.', 'aria-selected="true" data-ax-press="Settings.Views.' + tab + '"');
}
settings.fire('Settings.Dark look');
settings.has('Dark is off, done is on.', 'Hello ' + escaped);

const counter = render('counter');
counter.has('Pressed 0 times', 'One step is 10.');
for (const [action, n] of [['Add', 10], ['Add', 20], ['Less', 10], ['Reset', 0]]) {
    counter.fire('Counter.Keys.' + action);
    counter.has('Pressed ' + n + ' times', 'aria-valuenow="' + n + '"', 'style="width: ' + n + '%"');
}
counter.reset();

// Inspect additional projects as data only. The two writes in one press
// must both name the old values. The input also combines a binding with
// a separate explicit write, which must not overwrite the binding.
const dir = mkdtempSync(resolve(tmpdir(), 'axiom-file-state-'));
let rejected = 0;
try {
    writeFileSync(resolve(dir, 'other.ax'), 'remote: Text = "outside"\n');
    function project(parts, total = 100) {
        const source = String.raw`import { Column, Button, Input, Progress, Slider, Label } from "axiom:ui"
import { remote } from "./other.ax"
leftText: Text = "left </script> & \"quote\" $rightText"
rightText: Text = "right"
total: Number = ${total}
Column Demo { ${parts} }
`;
        writeFileSync(resolve(dir, 'page.ax'), source);
        const result = spawnSync(native[0], [...native.slice(1), dir, 'page.ax'], { encoding: 'utf8' });
        assert.ifError(result.error);
        assert.equal(result.stderr, '');
        return result;
    }
    const progress = 'Progress Filled { value = total }';
    const page = project(`
        Label "$leftText / $rightText"
        Label rightText "" " / " total " / " rightText { muted = on }
        Label "Sum " total "!"
        ${progress}
        Input Name { text = leftText, edit { rightText = leftText } }
        Button "Swap & more" {
            press {
                leftText = rightText
                rightText = leftText
                total = total + 2 * (7 - 3)
            }
        }`);
    assert.equal(page.status, 0, page.stdout.slice(0, 150));
    const { initial, data } = unpack(page.stdout);
    assert(initial.includes('left &lt;/script&gt; &amp; &quot;quote&quot; $rightText / right'));
    const composed = controls(initial, data);
    composed.has('right / 100 / right', 'Sum 100!');
    composed.fire('Demo.Swap & more');
    composed.has('Sum 108!', '$rightText / 108 / left &lt;/script&gt;');
    assert(initial.includes('aria-valuenow="100"'));
    assert(initial.includes('data-ax-press="Demo.Swap &amp; more"'));
    assert.deepEqual(data.state, { leftText: 'left </script> & "quote" $rightText', rightText: 'right', total: 100 });
    assert.deepEqual(data.events['Demo.Name'].edit, {
        bind: ['leftText', 'take'], lines: [['rightText', ['v', 'leftText']]],
    });
    assert.deepEqual(data.events['Demo.Swap & more'].press, {
        bind: null, lines: [
            ['leftText', ['v', 'rightText']], ['rightText', ['v', 'leftText']],
            ['total', ['+', ['v', 'total'], ['*', ['n', 2], ['-', ['n', 7], ['n', 3]]]]],
        ],
    });

    function checkRendered(source) {
        writeFileSync(resolve(dir, 'button.ax'), source);
        const html = execFileSync(native[0], [...native.slice(1), dir, 'button.ax']);
        if (oracle) {
            const expected = execFileSync(resolve(oracle), ['render', 'button.ax'], { cwd: dir });
            assert(html.equals(expected), 'button.ax differs from axiom render');
        }
        return unpack(html);
    }
    const checkPage = source => checkRendered(source).data;
    const single = checkPage(`import { Button } from "axiom:ui"
n: Number = 0
Button Test { press { n = n + 1 } }
`);
    assert.deepEqual(single.events.Test.press.lines, [['n', ['+', ['v', 'n'], ['n', 1]]]]);

    // A label just forwards its inputs. Only the two conditions in
    // Button need a decision tree. The parent follows its two children.
    const nested = checkPage(`import { Column, Label, Button, Flag, Tone } from "axiom:ui"
enabled: Flag = on
busy: Flag = off
shade: Tone = good
Column Form {
    Label "Status" { muted = busy, tone = shade }
    Button Test { enabled = enabled, loading = busy, press { enabled = off, busy = on, shade = bad } }
}
`);
    assert.equal(nested.words.length, 3);
    assert(nested.template.includes('ax-tone-\ue000shade\ue001'));
    assert(nested.template.includes('ax-muted-\ue000busy\ue001'));
    assert.equal(nested.words[2].on, '\ue000busy\ue0030\ue001');

    // Ordinals distinguish interactions without becoming visible labels.
    // A nested owner starts its own sequence and a named sibling consumes
    // no number. The integer state has the same page representation as a
    // whole Number. The page still uses JavaScript number arithmetic.
    const buttons = `import { Column, Divider, Button, Label } from "axiom:ui"
clicks: Integer = 0
Column Demo {
    Divider
    Label "Count $clicks"
    Button { press { clicks = clicks + 1 } }
    Button "Named" {}
    Column {
        Divider
        Button { press { clicks = clicks + 2 * 3 } }
    }
    Button { press { clicks = clicks - 3 } }
}
`;
    const actions = checkRendered(buttons);
    const pads = controls(actions.initial, actions.data);
    pads.has('Count 0', '>Named<');
    assert(!actions.initial.includes('>Button 1<'));
    for (const [path, count] of [['Button 1',1],['Column 1.Button 1',7],['Button 2',4]]) {
        pads.fire('Demo.' + path);
        pads.has('Count ' + count);
    }
    const choices = checkRendered(`import { RadioGroup, Radio } from "axiom:ui"
picked: Text = "Radio 2"
RadioGroup "Pick" {
    selected = picked
    Radio
    Radio
}
`);
    const radios = controls(choices.initial, choices.data);
    for (const part of ['Radio 1', 'Radio 2']) {
        assert.deepEqual(choices.data.events['Pick.' + part].press.bind, ['picked', 'choose', part]);
        radios.fire('Pick.' + part);
        radios.once('ax-border-accent');
    }
    radios.reset();
    for (const bad of ['clicks + 0.25', 'clicks / 2', 'clicks + "two"', 'clicks + missing']) {
        writeFileSync(resolve(dir, 'invalid.ax'), buttons.replace('clicks + 1', bad));
        const result = spawnSync(native[0], [...native.slice(1), dir, 'invalid.ax'], { encoding: 'utf8' });
        assert.equal(result.status, 1);
        assert.match(result.stdout, /^invalid\.ax axiomc \d+:\d+  [^<>\n]+\n$/);
        rejected++;
    }

    function reject(parts, total) {
        const result = project(parts, total);
        assert.equal(result.status, 1, parts);
        assert.match(result.stdout, /^page\.ax axiomc \d+:\d+  [^<>\n]+\n$/);
        rejected++;
    }
    for (const title of ['"x" missing', '"x" remote', '"x" total()', 'total rightText',
        '"x"total', '"x" "y"unknown', '"x" total.bad']) reject('Label ' + title);
    for (const action of [
        'missing = leftText', 'leftText = missing', 'remote = leftText', 'leftText = remote',
        'leftText = rightText, leftText = "again"', 'total = rightText',
    ]) reject('Button Test { press { ' + action + ' } }');
    reject('Input Name { text = leftText, edit { leftText = "again" } }');
    reject(progress, -1);
    reject(progress, 101);
    reject('Slider Test { change { total = total + 1 } }');
    reject('Button "Test\ue000" { press { total = total + 1 } }');
} finally {
    rmSync(dir, { recursive: true, force: true });
}

console.log('6 interactive pages, 22 events, 3 additional models, ' + rejected + ' rejections'
    + (oracle ? ', 8 byte comparisons' : '') + ' passed');
