// Run the actual generated module, including the compiler. Only the
// small programs embedded here and trusted compiler sources are run.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { execFileSync, spawnSync } from 'node:child_process';
import { readFileSync, readdirSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createAxiom, runAxiom } from './wasm-host.mjs';

const [executable] = process.argv.slice(2);
assert(executable, 'usage: node compiler/test-wasm.mjs AXIOMC');
const root = dirname(fileURLToPath(import.meta.url));
const native = (args, input) => execFileSync(resolve(executable), args, { input, maxBuffer: 64 << 20 });
const sources = new Map(readFileSync(join(root, 'units.txt'), 'utf8').trim().split('\n')
    .map(path => [path, readFileSync(join(root, path))]));
const target = ['compile', '--target', 'wasm32'];
const binary = native([...target, '--project', root, 'statements.ax']);
const compiled = new WebAssembly.Module(binary);
assert.deepEqual(WebAssembly.Module.exports(compiled), [{ name: 'main', kind: 'function' }]);
assert.deepEqual(WebAssembly.Module.imports(compiled).map(i => [i.module, i.name, i.kind]),
    ['read','write','exit','decimal','argument','input','path','workspace'].map(name => ['axiom', name, 'function']));
const compiler = await createAxiom(compiled);
const text = data => new TextDecoder('utf-8', { fatal: true }).decode(data);
const same = (got, expected, what) => assert(Buffer.from(got).equals(expected), what);
const library = join(root, '..', 'lib');
for (const name of readdirSync(library).filter(n => n.endsWith('.axiom'))) {
    const {status, output} = compiler.command(['library', 'axiom:' + name.slice(0, -6)], []);
    assert.equal(status, 0, name);
    same(output, readFileSync(join(library, name)), name);
}
same(compiler.compile(sources, 'statements.ax'), binary, 'portable fixed point');
same(compiler.command(['compile', '--project', '.', 'statements.ax'], sources).output, binary, 'default target');
const drivers = ['x86_64-linux', 'aarch64-linux', 'x86_64-macos', 'arm64-macos'];
const outputs = [...drivers, 'wasm32', 'x86_64-linux-elf', 'aarch64-linux-elf'];
for (const [action, names] of [['compile', outputs], ['driver', drivers]]) {
    const args = [action, '--list'];
    const list = compiler.command(args, [], 'not a program');
    assert.equal(list.status, 0);
    assert.equal(text(list.output), names.join('\n') + '\n');
    same(list.output, native(args, 'invalid source'), action + ' targets');
    for (const extra of ['', 'file.ax', '--target', '--list']) {
        const rejected = compiler.command([...args, extra], []);
        assert.equal(rejected.status, 2);
        assert.match(text(rejected.output), /^axiomc compile /);
    }
}
for (const platform of outputs.filter(name => name !== 'wasm32')) {
    const expected = native(['compile', '--target', platform, '--project', root, 'statements.ax']);
    same(compiler.compile(sources, 'statements.ax', platform), expected, platform);
}

// For the literal 3, enumerate every Boolean completion of both
// operands. Exercise both spellings on the native and portable readers.
{
    const choices = [['Text', [false]], ['Integer', [true]], ['Unit', [false, true]]];
    const check = (input, possible) => {
        const invalid = Number(!possible.has(true));
        const open = Number(possible.size === 2);
        const expected = 'scalar assignments only: checked ' + (1 - invalid - open) +
            ', open ' + open + ', invalid ' + invalid;
        const result = compiler.command(['values'], [], input);
        assert.equal(result.status, invalid, input);
        assert.equal(text(result.output).trimEnd().split('\n').at(-1), expected, input);
        const direct = spawnSync(resolve(executable), ['values'], {input});
        assert.equal(direct.status, invalid, input);
        same(result.output, direct.stdout, input);
    };
    for (const [a, xs] of choices) for (const [b, ys] of choices) {
        for (const [signs, operation] of [['|∪', (x,y) => x || y], ['&∩', (x,y) => x && y],
            ['\\∖', (x,y) => x && !y]]) {
            const results = new Set(xs.flatMap(x => ys.map(y => operation(x,y))));
            for (const sign of signs) check('x: ' + a + ' ' + sign + ' ' + b + ' = 3\n', results);
        }
    }
    for (const domain of ['Text & Missing', 'Integer |', 'Unit \\ Missing', 'Missing ∖ Integer']) {
        check('x: ' + domain + ' = 3\n', new Set([true, false]));
    }
}

// Only source files enter the module. The existing target files serve
// as independent references after generation has finished.
function rust(args, input, expected) {
    const {status, output} = compiler.command(['gen', ...args], input);
    assert.equal(status, 0, text(output).slice(0, 200));
    same(output, readFileSync(join(root, '..', 'crates', expected)), expected);
}
for (const name of ['artifact-policy', 'import-policy', 'diagnostic-policy', 'implementation-policy', 'name-policy', 'round-access', 'combination-plan', 'surface-plan', 'target-plan', 'number-grid']) {
    const file = name === 'implementation-policy' ? name + '.axiom' : name + '.ax';
    const source = sources.get(file) ?? readFileSync(name === 'implementation-policy'
        ? join(root, '..', 'src', file) : join(root, file));
    rust([file, '--to', 'rust'], new Map([[file, source]]), 'axiom-core/src/' + name.replace('-', '_') + '.rs');
}
for (const [name, output] of [['table-check', 'distribution_reader'], ['reliability', 'reliability_kernel']]) {
    const file = name + '.ax';
    rust([file, '--to', 'rust'], [[file, readFileSync(join(root, file))]], 'axiom-core/src/' + output + '.rs');
}
for (const [name, host, files] of [
    ['filename_reader', 'filename-input.ax', ['host.ax', 'filename-input.ax', 'filename-pattern.ax', 'filename-match.ax']],
    ['layout', 'format-input.ax', ['host.ax', 'format-input.ax', 'layout.ax']],
    ['doc_scanner', 'doc-input.ax', ['host.ax', 'doc-input.ax', 'doc-scanner.ax', 'unicode-ranges.ax', 'unicode-lookup.ax', 'snippet-svg.ax', 'source-scanner.ax']],
    ['word_reader', 'word-input.ax', ['host.ax', 'word-input.ax', 'word-reader.ax']],
    ['resolution', 'resolution-input.ax', ['host.ax', 'resolution-types.ax', 'resolution-input.ax', 'resolution.ax']],
    ['domain_reader', 'domain-input.ax', ['host.ax', 'domain-input.ax', 'domain-reader.ax']],
    ['body_reader', 'body-input.ax', ['host.ax', 'expression-order.ax', 'body-types.ax', 'body-input.ax', 'body-reader.ax']],
    ['import_reader', 'import-input.ax', ['host.ax', 'import-types.ax', 'import-input.ax', 'import-reader.ax']],
    ['declaration_shapes', 'declaration-input.ax', ['host.ax', 'declaration-types.ax', 'declaration-input.ax', 'declaration-shapes.ax', 'document-walk.ax']],
]) {
    rust(['--to', 'rust', '--interface', host, '--units', ...files],
        new Map(files.map(file => [file, sources.get(file)])), 'axiom-core/src/' + name + '.rs');
}
for (const size of [55, 56, 63, 64, 65, 119, 120, 127, 128, 129]) {
    const source = Buffer.from('Flag = {off, on}\n// π'.padEnd(size - 1, 'x'));
    assert.equal(source.length, size);
    const hash = createHash('sha256').update(source).digest('hex');
    const result = compiler.command(['gen', 'flags.ax', '--to', 'rust'], new Map([['flags.ax', source]]));
    assert.equal(result.status, 0, text(result.output).slice(0, 200));
    assert(text(result.output).split('\n')[0].includes('sha256:' + hash));
}
// Render the published paths from Axiom buffers alone, including the
// two skill locations. No output is available to a compiler request.
{
    const inventory = compiler.command(['render', '--project', '.', 'artifacts.axiom', 'editor'],
        new Map([['artifacts.axiom', readFileSync(join(root, 'artifacts.axiom'))]]));
    assert.equal(inventory.status, 0, text(inventory.output).slice(0, 180));
    const recipes = text(inventory.output).trim().split('\n').map(row => row.split(' '));
    let count = 0;
    for (const folder of ['src/pages', 'src/settings']) {
        const path = join(root, '..', folder);
        const files = new Map(readdirSync(path).filter(n => n.endsWith('.axiom')).map(n => [n, readFileSync(join(path, n))]));
        for (const [dest, action, flag, dir, ...args] of recipes) {
            if (dir !== folder) continue;
            const result = compiler.command([action, flag, '.', ...args], files);
            assert.equal(result.status, 0, dest + ' ' + text(result.output).slice(0, 180));
            same(result.output, readFileSync(join(root, '..', dest)), dest);
            count++;
        }
    }
    // Git paths come from the same inventory, with a separate destination.
    const rule = recipes.find(([dest]) => dest === '.gitignore');
    const inputs = new Map(['compiler/artifacts.axiom', 'src/settings/gitignore.axiom']
        .map(file => [file, readFileSync(join(root, '..', file))]));
    const git = compiler.command(rule.slice(1), inputs);
    assert.equal(git.status, 0, text(git.output).slice(0, 180));
    same(git.output, readFileSync(join(root, '../.gitignore')), '.gitignore');
    const paths = text(git.output).split('\n').filter(line => line.startsWith('!/')).map(line => line.slice(2));
    assert.deepEqual(paths.sort(), [...recipes.map(([dest]) => dest), 'compiler/seed.wasm', 'LICENSE', 'GOALS.md',
        'crates/axiom-core/src/artifact.rs', 'crates/axiom-core/tests/artifact.rs'].sort());
    assert.equal(count + 1, 96);
    // A single data edit must reach both registries without leaking format-specific fields.
    const plugin = 'plugin.axiom';
    const keyword = 'a"b\\c$owner';
    const data = readFileSync(join(root, '../src/settings', plugin), 'utf8')
        .replace('Keyword "mcp"', () => 'Keyword ' + JSON.stringify(keyword));
    for (const format of ['ClaudePlugin', 'AgentPlugin']) {
        const result = compiler.command(['render', '--project', '.', plugin, 'settings', '--to', plugin, format],
            new Map([[plugin, data]]));
        assert.equal(result.status, 0, text(result.output).slice(0, 180));
        const json = JSON.parse(text(result.output));
        assert.equal(json.keywords.at(-1), keyword);
        assert.equal(Object.hasOwn(json, 'skills'), format === 'ClaudePlugin');
        assert.equal(Object.hasOwn(json, '$schema'), format === 'AgentPlugin');
    }
    console.log('WebAssembly reproduced', count, 'documents and configuration files.');
}
const planFile = 'build.spec.axiom';
const planSource = readFileSync(join(root, '../crates/axiom-cli/src', planFile));
rust(['--to', 'rust', '--project', '.', planFile], new Map([[planFile, planSource]]), 'axiom-cli/src/build_plan.rs');
const setup = 'setup.spec.axiom';
rust(['--to', 'rust', '--project', '.', setup],
    new Map([[setup, readFileSync(join(root, '..', 'crates', 'axiom-cli', 'src', setup))]]), 'axiom-cli/src/setup_flow.rs');
for (const [file, entry, output] of [
    ['src/reserved-names.axiom', 'targets', 'reserved_names.rs'],
    ['src/records.axiom', 'messages', 'records.rs'],
]) {
    const files = new Map([[file, readFileSync(join(root, '..', file))]]);
    const result = compiler.command(['render', '--project', '.', file, entry], files);
    assert.equal(result.status, 0, text(result.output).slice(0, 200));
    same(result.output, readFileSync(join(root, '../crates/axiom-core/src', output)), output);
}
{
    const units = ['host.ax', 'colour-types.ax', 'colour-input.ax', 'colour-scanner.ax'];
    const files = new Map(units.map(file => [file, readFileSync(join(root, file))]));
    rust(['--to', 'rust', '--interface', 'colour-input.ax', '--units', ...units],
        files, 'axiom-core/src/colour_scanner.rs');
    files.set('colour-sample.ax', readFileSync(join(root, 'colour-sample.ax')));
    const module = new WebAssembly.Module(compiler.compile(files, 'colour-sample.ax'));
    for (const [input, spans] of [
        ['0<p>', '0 1 7\n1 2 3\n2 3 7\n'],
        ['1a{b:1}', '0 1 9\n2 3 8\n3 4 7\n4 5 5\n'],
        ['2[🙂]+', '0 6 1\n6 7 5\n'],
        ['3"key":true', '0 5 8\n5 6 7\n6 10 6\n'],
        ['4% π', '0 4 4\n'],
        ['5é $name', '0 3 1\n3 8 2\n'],
    ]) {
        const result = runAxiom(module, [], [], input);
        assert.equal(result.status, 0);
        assert.equal(text(result.output), spans, input);
    }
}
{
    const units = ['host.ax', 'nix-input.ax', 'nix-writer.ax'];
    const files = new Map([...units, 'nix-sample.ax'].map(file => [file, readFileSync(join(root, file))]));
    rust(['--to', 'rust', '--interface', 'nix-input.ax', '--units', ...units],
        files, 'axiom-core/src/nix_writer.rs');
    const writer = new WebAssembly.Module(compiler.compile(files, 'nix-sample.ax'));
    const output = runAxiom(writer);
    assert.equal(output.status, 0);
    assert.equal(text(output.output), "# Generated by `axiom gen --to nix` from fixture.axiom, instance pc.\n# Edit the Axiom file and generate again; a change made here is lost.\n{ config, lib, pkgs, ... }:\n{\n  networking.hostName = \"unit\";\n  packages = [ pkgs.git (lib.mkDefault pkgs.jq) ];\n  \"with\" = ''\n    a ''\\'''${x}\n  '';\n  \"a b\" = \"π \\${x}\";\n  offsets = [ (-11) ];\n}\n");
}
{
    const units = ['host.ax', 'markdown-input.ax', 'markdown-reader.ax'];
    // Compile without a scanner, project loader or code generator in the input.
    const files = new Map();
    for (const file of [...units, 'unicode-lookup.ax', 'unicode-ranges.ax', 'markdown-sample.ax']) files.set(file, readFileSync(join(root, file)));
    rust(['--to', 'rust', '--interface', 'markdown-input.ax', '--units', ...units],
        files, 'axiom-core/src/markdown_reader.rs');
    const reader = new WebAssembly.Module(compiler.compile(files, 'markdown-sample.ax'));
    for (const [input, expected] of [
        ['- a\n\u3000b', '<ul>\n<li>a\nb</li>\n</ul>\n'],
        ['\u0345_x_ Ⅲ_y_ _z_', '<p>\u0345_x_ Ⅲ_y_ <em>z</em></p>\n'],
        ['**[x](javascript:a)**', '<p><strong>x</strong></p>\n'],
        ['# A & B\n\n> *ü*', '<h1>A &amp; B</h1>\n<blockquote>\n<p><em>ü</em></p>\n</blockquote>\n'],
        ['~~~\nx\n\n', '<pre><code>x\n</code></pre>\n'],
    ]) {
        const result = runAxiom(reader, [], [], input);
        assert.equal(result.status, 0);
        assert.equal(text(result.output), expected, input);
    }
}
{
    const units = ['host.ax', 'digest-input.ax', 'digest-core.ax', 'stamp-reader.ax'];
    const files = new Map(units.map(file => [file, readFileSync(join(root, file))]));
    rust(['--to', 'rust', '--interface', units[1], '--units', ...units],
        files, 'axiom-core/src/digest_core.rs');
}
{
    const units = ['host.ax', 'dependency-input.ax', 'dependency-plan.ax'];
    const files = new Map(units.map(file => [file, readFileSync(join(root, file))]));
    rust(['--to', 'rust', '--interface', units[1], '--units', ...units],
        files, 'axiom-core/src/dependency_plan.rs');
    const entry = 'dependency-sample.ax';
    files.set(entry, readFileSync(join(root, entry)));
    const program = new WebAssembly.Module(compiler.compile(files, entry));
    const analyze = bytes => runAxiom(program, [], [], Uint8Array.from(bytes));
    const cycle = analyze([4, 1,1,1, 0,2,0,2, 0,1,3, 2,1,2]);
    assert.equal(cycle.status, 0);
    assert.deepEqual([...cycle.output], [0,3,3, 0,3,2, 2,2,1, 2,2,0]);
    assert.equal(analyze([0]).status, 0);
    assert.equal(analyze([1,0,1]).status, 2);
    assert.equal(analyze([1,0,1,1]).status, 3);

    files.delete(entry);
    const aliases = 'alias-sample.ax';
    files.set(aliases, readFileSync(join(root, aliases)));
    const resolve = new WebAssembly.Module(compiler.compile(files, aliases));
    const cuts = bytes => runAxiom(resolve, [], [], Uint8Array.from(bytes));
    // The first name reaches the cycle before either cycle member is visited.
    const chain = cuts([6, 2,3,2,1,6,0]);
    assert.equal(chain.status, 0);
    assert.deepEqual([...chain.output], [2,2,1,1,1,1]);
    assert.equal(cuts([0]).status, 0);
    assert.equal(cuts([1]).status, 2);
    assert.equal(cuts([1,2]).status, 3);

    files.delete(aliases);
    files.set('ordinal.ax', new TextEncoder().encode(`import { fitKind, indexAlternative, selectAlternative } from "./dependency-plan.ax"

main: Integer -> Integer ! {} = {
    unused => {
        if fitKind(naturalKind, integerKind, false) != asInteger { return 1 }
        if fitKind(integerKind, numberKind, false) != asNumber { return 2 }
        if fitKind(numberKind, naturalKind, false) != noFit { return 3 }
        if fitKind(otherKind, choiceKind, false) != tryUnion { return 4 }
        if fitKind(choiceKind, choiceKind, true) != keepValue { return 5 }
        if selectAlternative(0, true).ordinal != 0 - 1 { return 6 }
        for i in 0..1023 {
            let slot = indexAlternative(0, i)
            if indexAlternative(slot, i + 1) != slot { return 7 }
            let read = selectAlternative(slot, false)
            if read.ordinal != i or read.next != slot { return 8 }
            let first = selectAlternative(slot, true)
            if first.ordinal != i { return 9 }
            let twice = selectAlternative(first.next, true)
            if twice.ordinal != 0 - 2 or twice.next != first.next { return 10 }
        }
        return 0
    }
}`));
    const ordinal = new WebAssembly.Module(compiler.compile(files, 'ordinal.ax'));
    assert.equal(runAxiom(ordinal, [], [], new Uint8Array()).status, 0);
    files.delete('ordinal.ax');
    files.set('literal-sample.ax', new TextEncoder().encode(`import { Terminal } from "axiom:effects"
import { Storage } from "./host.ax"
import { graphGet, graphPut } from "./dependency-input.ax"
import { literalPath } from "./dependency-plan.ax"

main: Integer -> Integer ! {Terminal, Storage} = {
    unused in Integer => {
        store(0, 3)
        for direct in 0..1 {
            for mask in 0..4095 {
                var bits = mask
                for v in 0..2 {
                    graphPut(v, 2, 0)
                    graphPut(v, 6, 0)
                    store(22 + v, 4 * v)
                    for i in 0..3 {
                        var entry = 0 - 3
                        if bits % 2 == 1 {
                            if i < 3 { entry = i }
                            else {
                                if direct == 1 { graphPut(v, 6, 4) }
                                else { entry = 0 - 2 }
                            }
                        }
                        store(26 + 4 * v + i, entry)
                        bits = quotient(bits, 2)
                    }
                }
                store(25, 12)
                let size = literalPath(0, 3)
                put(size)
                for i in 0..size - 1 {
                    put(graphGet(i, 0))
                    put(graphGet(i, 1))
                }
            }
        }
        return 0
    }
}`));
    const literals = new WebAssembly.Module(compiler.compile(files, 'literal-sample.ax'));
    const paths = runAxiom(literals, [], [], new Uint8Array());
    assert.equal(paths.status, 0);
    const expected = [];
    for (const direct of [false, true]) {
        for (let mask = 0; mask < 4096; ++mask) {
            // Enumerate simple paths independently, with no global visited set.
            function find(v, path) {
                if (path.includes(v)) return null;
                const choices = mask >> (4 * v);
                if (direct && (choices & 8)) return [v, 3];
                for (let w = 0; w < 3; ++w) {
                    if (!(choices & (1 << w))) continue;
                    const tail = find(w, [...path, v]);
                    if (tail) return [v, w, ...tail];
                }
                return choices & 8 ? [v, 3] : null;
            }
            const path = find(0, []) ?? [];
            expected.push(path.length / 2, ...path);
        }
    }
    assert.deepEqual([...paths.output], expected);
}
console.log('WebAssembly reproduced all thirty Rust modules.');

const edited = new Map(sources);
edited.set('statements.ax', text(sources.get('statements.ax')).replace('Native contracts and bodies checked.', 'Rebuilt reader.'));
const replacement = await createAxiom(compiler.compile(edited, 'statements.ax'));
assert.equal(text(replacement.command(['check'], [], 'main: Integer -> Integer ! {} = { x => 0 }').output), 'Rebuilt reader.\n');
same(replacement.compile(sources, 'statements.ax'), binary, 'removing an edit restores original compiler');

const files = new Map([['a.ax', 'import { T } from "./d/../b.ax"\nuses T\n'],
    ['b.ax', 'T\n'], ['d', null]]);
assert(compiler.workspace(files, ['a.ax']).complete);
const settings = new Map([
    ['axiom.axiom', 'Axiom {\n names { set = PascalCase, member = snake_case }\n language = de\n}\n'],
    ['app.ax', '猫\nΣύνολο = {τιμή_α, τιμή_Β}\n𐐀z\n// the and 猫 犬\n'],
]);
assert.deepEqual(compiler.workspace(settings, ['app.ax']).findings.map(f => f.code),
    ['name-case', 'name-case', 'language']);
for (const [rule, name, codes] of [
    ['regex"^(a+)+$"', 'a'.repeat(40) + 'b.ax', ['file-name-open']],
    ['regex"ab"', 'zab.ax', ['file-name']],
    ['"ab"', 'zab.ax', []],
    ['regex"(' + '('.repeat(31) + 'a' + ')'.repeat(32) + '\\.ax"', 'a.ax', []],
    ['regex"[z-a]"', 'a.ax', ['settings-value']],
]) {
    const data = new Map([['axiom.axiom', 'Axiom { files = ' + rule + ' }\n'], [name, 'X\n']]);
    const findings = compiler.workspace(data, [name]).findings;
    assert.deepEqual(findings.map(f => f.code), codes, rule);
}
assert.equal(compiler.workspace(files, ['a.ax'], 'definitions').items[0].targets[0].path, 'b.ax');
files.delete('d');
assert.equal(compiler.workspace(files, ['a.ax']).errors[0].code, 'io');
files.set('d/f.ax', '');
assert(compiler.workspace(files, ['a.ax']).complete);
files.set('b.ax', 'M\n');
assert(compiler.workspace(files, ['a.ax']).findings.some(f => f.code === 'missing-import-name'));
files.delete('b.ax');
assert(compiler.workspace(files, ['a.ax']).findings.some(f => f.code === 'missing-import'));
const english = '// 🐝\nRange = 1 through 4\nnumber: Range = 7\n';
const words = new Map([['axiom.ax', 'Axiom { notation = en }\n'], ['main.ax', english]]);
const finding = compiler.workspace(words, ['main.ax']).findings[0];
assert.equal(finding.source, 'original');
assert.equal(english.slice(finding.start, finding.end), '7');
assert.equal(finding.start, english.indexOf('7'));
assert(text(compiler.command(['workspace', '.', 'main.ax'], words).output).startsWith(
    'main.ax:' + Buffer.byteLength(english.slice(0, finding.start)) + '  invalid-value'));
const absent = compiler.workspace(files, ['missing.ax']);
assert.equal(absent.status, 66);
assert.equal(absent.complete, false);
assert.equal(absent.errors[0].code, 'cannot-read-entry');
assert.throws(() => compiler.workspace(files, ['../a.ax']));
assert.throws(() => compiler.workspace([['a.ax',''],['a.ax','']], ['a.ax']));
assert.throws(() => compiler.workspace([['d',''],['d/a.ax','']], ['d/a.ax']));
assert.throws(() => compiler.tokens('\ud800'));
const typing = '/* 🐝 */\na: Text = "ü"\n{([)] ] tag"😀\n/*';
const {status, ...scan} = compiler.tokens(typing);
assert.equal(status, 0);
assert.deepEqual(scan, JSON.parse(native(['tokens'], typing)));
assert.equal(compiler.command(['check','missing.ax']).status, 66);

let checks = 0;
function build(source) {
    const {status,output} = compiler.command(target, [], source);
    assert.equal(status, 0, status ? text(output) : '');
    same(output, native(target, source), 'program module differs between hosts');
    return new WebAssembly.Module(output);
}
function execute(program, code, expected = '', stdin = '', args = [], snapshots = []) {
    const result = runAxiom(program, args, snapshots, stdin);
    assert.equal(result.status, code, 'exit for input ' + stdin);
    assert.equal(text(result.output), expected);
    checks++;
}

{
    const short = readFileSync(join(root, 'browser/fibonacci.ax'), 'utf8');
    const transform = (args, source) => compiler.command([...args, 'local.ax'], [['local.ax', source]]);
    const expand = source => transform(['view', '--from', 'compact'], source);
    const long = expand(short);
    assert.equal(long.status, 0);
    const stored = text(long.output);
    assert(stored.includes('var a = 0') && stored.includes('let next = a + b'));
    const again = transform(['view', '--as', 'compact'], stored);
    assert.equal(again.status, 0);
    assert.equal(text(again.output), short);
    for (const platform of outputs) {
        const args = ['compile', '--target', platform];
        const compact = transform([...args, '--from', 'compact'], short);
        const ordinary = transform(args, stored);
        assert.equal(compact.status, 0, platform);
        assert.equal(ordinary.status, 0, platform);
        same(compact.output, ordinary.output, 'local bindings ' + platform);
    }
    execute(build(stored), 55);
    for (const invalid of ['a = b\n        a <- b', 'missing <- b', 'let constant = 3\n        constant <- b', 'a = b']) {
        assert.equal(transform([...target, '--from', 'compact'], short.replace('a <- b', invalid)).status, 1);
    }
}

{
    const names = ['domain', 'range', 'image', 'preimage', 'inverse', 'compose', 'product', 'power', 'symmetricDifference'];
    const defs = names.map(name => name + ': Integer -> Integer ! {} = { x => x+1 }').join('\n');
    const main = 'main: Integer -> Integer ! {} = { n => ' + names.map(name => name + '(0)').join('+') + ' }\n';
    execute(build(defs + '\n' + main), names.length);
    const files = new Map([
        ['main.ax', 'import { ' + names.join(', ') + ' } from "./values.ax"\n' + main],
        ['values.ax', defs + '\n'],
    ]);
    const project = compiler.command([...target, '--project', '.', 'main.ax'], files);
    assert.equal(project.status, 0);
    execute(new WebAssembly.Module(project.output), names.length);
}

{
    // A single row exceeds the uncompressed 32-product budget.
    // Sharing both axes independently would invent off-diagonal edges.
    const row = Array.from({length: 128}, (_, i) => '(1, ' + i + ')').join(', ');
    execute(build(`R = {${row}, (1, 1), (2, 128)}
main: Integer -> Integer ! {} = {
    n => {
        if count(R) != 129 or count(inverse(R)) != 129 { return 1 }
        if image(R, {1}) != 0..127 or preimage(R, {128}) != {2} { return 2 }
        if (2, 1) in R or (1, 128) in R { return 3 }
        return 0
    }
}
`), 0);
}

{
    const source = readFileSync(join(root, 'elf/membership.ax'), 'utf8');
    for (const invalid of [
        'Allowed < Words', 'Words == Token', 'disjoint(Allowed, 42)',
        'Stage >= Bool', 'Allowed <= (input)', 'only == 5',
        'count(power(1..63)) == 0', 'count(power(1..62) * Bool) == 0',
        '(1, 2) in Pairs', '(1, "for") in Allowed', 'Allowed in Pairs',
        'power(Allowed) == Pairs', 'count(product(Allowed)) == 0',
        'image(Allowed, {1}) == {}', 'compose(Edges, Stage) == {}',
        'preimage(Routes, {1}) == {}', 'inverse(Allowed) == {}',
        'range(Routes) == Stops', 'domain(Allowed) == {}', 'symmetricDifference(Stage, Bool) == {}',
        'count({(1, 2, 3)}) == 1', 'image(Routes, {"a"}) == {}',
    ]) {
        const bad = compiler.command(target, [], source.replace('not proper', invalid));
        assert.equal(bad.status, 1, invalid);
        assert.match(text(bad.output), /^axiomc /);
    }
    for (const bad of [
        source.replace('received => active', 'received => { return active }'),
        source.replace('Stage -> Outcome ! {}', 'Stage -> Outcome ! {Terminal}'),
        source.replace('received => active', 'pending => active'),
        source.replace('received => active', ''),
    ]) assert.equal(compiler.command(target, [], bad).status, 1);
    const query = build(source);
    execute(query, 0, '', '3ZA');
    execute(query, 5, '', '5ZA');
    execute(query, 6, '', '3ZZ');
    for (const name of ['Integer', 'Natural', 'Token', 'Allowed & Words', 'Words | Allowed',
        'Integer | Points', 'Points | Natural', 'Natural \\ Points',
        'Words & Token', '1..', 'Allowed |', '(Words', 'MissingSet']) {
        const bad = compiler.command(target, [], source.replace('count(Huge)', 'count(' + name + ')'));
        assert.equal(bad.status, 1, name);
        assert.match(text(bad.output), /^axiomc /);
    }
    for (const replacement of ['"3" in Allowed', '3 in Words', '3 in Missing']) {
        const bad = compiler.command(target, [], source.replace('3 in Allowed', replacement));
        assert.equal(bad.status, 1, replacement);
        assert.match(text(bad.output), /^axiomc /);
    }
}

// Holes and repetitions are diagnosed before any target bytes are written.
{
    const state = 'State = {pending, received, failed}';
    const reply = 'State = Text | {pending, failed}';
    for (const [declaration, domain, rows, message] of [
        [state, 'State', 'received => 1', 'Missing case pending'],
        [state, '{pending, failed}', 'pending => 0', 'Missing case failed'],
        [state, 'State', 'pending => 0; pending => 1', 'Repeated case pending'],
        [state, 'Bool', 'true => 0', 'Missing case false'],
        [reply, 'State', 's in Text => 1; pending => 0', 'Missing case failed'],
        [reply, 'State', 'pending => 0; failed => 1', 'Missing case Text'],
        [reply, 'State', 's in Text => 0; t in Text => 1', 'Repeated case Text'],
        ['State = {grün, rot}', 'State', 'rot => 1', 'Missing case grün'],
        [state, '(State, Bool)', '(pending, false) => 0', 'Missing case (pending, true)'],
    ]) {
        const source = declaration + '\nf: ' + domain + ' -> Integer ! {} = { ' + rows +
            ' }\nmain: Integer -> Integer ! {} = { n => 0 }\n';
        const offset = message.startsWith('Missing') ? source.indexOf('}\nmain') :
            source.lastIndexOf('; ') + 2;
        const column = Buffer.byteLength(source.slice(source.indexOf('\n') + 1, offset)) + 1;
        for (const args of [['check'], target]) {
            const result = compiler.command(args, [], source);
            assert.equal(result.status, 1, source);
            assert.equal(text(result.output), 'axiomc 2:' + column + '  ' + message + '\n', source);
        }
    }
}

// More Axiom can raise the share without replacing any host code.
{
    const pace = build(readFileSync(join(root, '../scripts/self-hosting.ax'), 'utf8'));
    const flat = 'replacedPerDay 0\nreplacedPerDaySquared 0\nbaselinePointsPerDay 0\n';
    execute(pace, 0, 'percent 75\npointsPerDay 150\npointsPerDaySquared 0\n' + flat, '', ['1', '3', '3', '3', '9', '3']);
    execute(pace, 0, 'percent 75\npointsPerDay 300\npointsPerDaySquared 1800\n' + flat, '', ['1', '3', '1', '3', '9', '3']);
    execute(pace, 2, '', '', ['1', '3', '0', '0', '9', '3']);
    execute(pace, 2, '', '', ['1', '3', '3', '3', '-1', '3']);
}
// The editor and evaluator use the Rust projection of these same rules.
{
    const routes = new Map(sources);
    routes.set('route-sample.ax', readFileSync(join(root, 'route-sample.ax')));
    execute(new WebAssembly.Module(compiler.compile(routes, 'route-sample.ax')), 0);
}

// Probe the shared grammar in its byte-addressed host, including
// UTF-8, adjacent dots and a nested expression containing its own by.
const grammar = new Map(sources);
grammar.set('statements.ax', `import { lowerWindow, LowerIssue, loopWindow, controlWindow, statementEnd } from "./body-reader.ax"
import { treeInput, treeScan } from "./structure-lex.ax"
` + text(sources.get('statements.ax')).split('\nmain:')[0] + `
main: Integer -> Integer ! {Terminal, Storage, Process, Files, ExtendedStorage} = {
    unused => {
        let end = treeInput(0)
        treeScan(1, end)
        let plan = lowerWindow(1, end)
        if plan.issue == missingName { return 4 }
        if plan.issue == missingValue { return 5 }
        if plan.issue == badBinding { return 6 }
        if plan.value > 1 {
            decimal(plan.inner - 1)
            put(32)
            decimal(plan.stop - 1)
            put(32)
            decimal(plan.value - 1)
            return 0
        }
        let round = loopWindow(1, end)
        if round.close == end { return 1 }
        if round.dots == round.opening { return 2 }
        decimal(round.dots - 1)
        put(32)
        decimal(round.stepAt - 1)
        put(32)
        let at = round.close + 1
        let part = controlWindow(at, end)
        if part.other == end { return 3 }
        decimal(part.other - 1)
        put(32)
        decimal(statementEnd(at, end, 59) - 1)
        return 0
    }
}`);
const probe = new WebAssembly.Module(compiler.compile(grammar, 'statements.ax'));
const loopText = 'for ö in point.x..f(by, n) by 2 {}if true { pass }\nelse if false { pass };return 1';
const offsets = ['..', 'by 2', 'if false', ';'].map(s => Buffer.byteLength(loopText.slice(0, loopText.indexOf(s))));
execute(probe, 0, offsets.join(' '), loopText);
execute(probe, 1, '', 'for i in 1..3 by {}');
execute(probe, 2, '', 'for i in point.x {}');
execute(probe, 2, '', 'for i in a. .b {}');
execute(probe, 4, '', 'let = 8');
execute(probe, 5, '', 'var x =');
execute(probe, 6, '', 'let x stray = 7');
execute(probe, 6, '', 'var x: = 7');
execute(probe, 0, '9 9 8', 'let x = 7');
execute(probe, 0, '7 21 23', 'let x: List(Integer) = [7]');
execute(probe, 0, '2 9 13', 'q[f(1), 2] = y');

// Field names and ordinals resolve to the same slots, even inside a
// nested record with a default. Generated headers digest the input.
{
    const source = args => `Point { x: Integer, y: Integer = 4 }
Pair { a: Point, b: Point }
make: Integer -> Pair ! {} = { n => Pair(Point(${args}), Point(y: 5, x: n + 1)) }
`;
    const main = 'main: Integer -> Integer ! {} = { n => { let p = make(3); return p.a.x * 10 + p.a.y + p.b.x + p.b.y } }';
    const short = source('n') + main;
    same(native(target, short), native(target, source('x: n') + main), 'positional record');
    execute(build(short), 43);
    for (const lang of ['rust', 'typescript']) {
        const gen = args => compiler.command(['gen', 'pair.ax', '--to', lang], [['pair.ax', source(args)]]);
        const body = args => {
            const result = gen(args);
            assert.equal(result.status, 0, text(result.output));
            return text(result.output).split('\n').slice(1).join('\n');
        };
        assert.equal(body('n'), body('x: n'));
        for (const invalid of ['n, 1, 2', 'n, y: 1', 'x: n, 1', 'true', '']) {
            assert.equal(gen(invalid).status, 1, lang + ' accepted Point(' + invalid + ')');
        }
    }
}

// The labels of a product are not parameter names. Exercise each row
// through byte-addressed input, including a call to a later function.
const fares = readFileSync(join(root, 'browser/fares.ax'), 'utf8');
const sameLine = fares.replaceAll(/(\d)\n    \(/g, '$1; (');
execute(build(sameLine), 12);
execute(build(sameLine.replace('=> 12', '=> { let n = 7; return n + 5 }')), 12);
for (const [ticket, local, outer] of [['single',3,5], ['group',8,12], ['day',14,21]]) {
    for (const [zone, price] of [['local',local], ['outer',outer]]) {
        execute(build(fares.replace('fare(group, outer)', 'fare(' + ticket + ', ' + zone + ')')), price);
    }
}
for (const lang of ['cpp', 'rust', 'swift', 'typescript']) {
    const args = ['gen', 'fares.ax', '--to', lang];
    const gen = src => compiler.command(args, [['fares.ax', src]]);
    const result = gen(fares);
    assert.equal(result.status, 0, text(result.output).slice(0, 160));
    same(result.output, native(['gen',join(root, 'browser/fares.ax'),'--to',lang]), lang + ' product');
    for (const src of [fares.replace('(day, outer) => 21',''), fares.replace('(day, outer)', '(day, local)')]) {
        const rejected = gen(src);
        assert.equal(rejected.status, 1);
        assert.doesNotMatch(text(rejected.output), /Generated by/);
    }
}

// Flat alternatives share one join. A missing fallback or a single
// arm without a return still leaves a path out of the function.
const chain = Array.from({length: 2049}, (_, i) => `if n == ${i} { return ${i} }`).join('\nelse ');
execute(build(`choose: Integer -> Integer ! {} = { n => {
${chain}
else { return -1 }
} }
main: Integer -> Integer ! {} = { n => {
    if choose(0) != 0 or choose(1024) != 1024 { return 1 }
    if choose(2048) != 2048 or choose(2049) != -1 { return 2 }
    return 0
} }`), 0);
for (const suffix of ['', 'else if n == 2 { pass } else { return 3 }']) {
    const src = `main: Integer -> Integer ! {} = { n => { if n == 1 { return 0 } ${suffix} } }`;
    const bad = compiler.command(target, [], src);
    assert.equal(bad.status, 1);
    assert.match(text(bad.output), /return|result/);
}
// Five possible offsets in a packed word. Only the spelling changes,
// so target instruction bytes must agree even on a four-byte scalar.
const rename = name => `main: Integer → Integer ! {} = { ${name} in Integer => ${name} + 42 }`;
const asciiName = rename('value');
const targetsForNames = ['wasm32', 'x86_64-linux', 'aarch64-linux', 'x86_64-macos',
    'arm64-macos', 'x86_64-linux-elf', 'aarch64-linux-elf'];
for (const platform of targetsForNames) {
    const args = ['compile', '--target', platform];
    const reference = native(args, asciiName);
    for (const name of ['größe', '東京', '𐐀٢', '_Φ²', 'xⅢ']) {
        const source = rename(name).replaceAll(' ', '\u2003');
        const result = compiler.command(args, [], source);
        assert.equal(result.status, 0, name);
        same(result.output, reference, name + ' ' + platform);
        same(result.output, native(args, source), 'native ' + name + ' ' + platform);
    }
}
for (let offset = 0; offset < 5; ++offset) {
    execute(build(' '.repeat(offset) + rename('𐐀٢')), 42);
}
for (const name of ['٢bad', 'e\u0301', '🐝', 'x\u0085', 'x\u200d']) {
    const result = compiler.command(target, [], rename(name));
    assert.equal(result.status, 1, name);
    assert.match(text(result.output), /^axiomc [0-9]+:[0-9]+  [^\n]+\n$/);
}
// An escaped scalar can start in any lane and span three or four
// packed words. The output depends only on the decoded UTF-8 bytes.
const escapedProgram = body => 'import { Terminal } from "axiom:effects"\n' +
    'main: Integer -> Integer ! {Terminal} = { n => line("' + body + '") }';
const rawText = 'Zürich-٤٢🐝𐀀' + String.fromCodePoint(0x10ffff);
const escapedText = String.raw`Z\u00fcrich-\u0664\u0662\uD83D\uDC1D\ud800\udc00\udbff\udfff`;
for (const platform of targetsForNames) {
    const args = ['compile', '--target', platform];
    const expected = native(args, escapedProgram(rawText));
    for (let offset = 0; offset < 5; ++offset) {
        const src = ' '.repeat(offset) + escapedProgram(escapedText);
        const result = compiler.command(args, [], src);
        assert.equal(result.status, 0, platform);
        same(result.output, expected, 'escapes ' + platform + ' lane ' + offset);
        same(native(args, src), expected, 'native escapes ' + platform);
    }
}
execute(build(escapedProgram(escapedText)), 0, rawText + '\n');
for (const suffix of ['0000', 'D800', 'dfff', 'D800\\u0001', 'dc00\\ud800', '123', '00xx']) {
    const src = escapedProgram('ok\\u' + suffix);
    const result = compiler.command(target, [], src);
    assert.equal(result.status, 1, suffix);
    assert.match(text(result.output), /^axiomc [0-9]+:[0-9]+  [^\n]+\n$/);
}
// A name allocation between two literals must not move the second
// half of a pair. Lookup at capacity still accepts an escaped alias.
{
    execute(build(`main: Integer -> Integer ! {} = {
        n => {
            let first = "alpha"
            let between = n + 1
            let second = "beta"
            return count(first) + count(second) + between
        }
    }`), 10);
    const rows = Array.from({ length: 8191 }, (_, i) =>
        `        if n == ${i + 1} { return count("probe${i}") }`).join('\n');
    const program = extra => `main: Integer -> Integer ! {} = {
    n => {
${rows}
        return count("\\u0070robe0") + count("probe${extra}")
    }
}`;
    execute(build(program(8190)), 15);
    const refused = compiler.command(target, [], program(8191));
    assert.equal(refused.status, 1);
    assert.match(text(refused.output), /^axiomc [0-9]+:[0-9]+  [^\n]*limit exceeded\n$/);
}

const collisions = `
π: Integer -> Integer ! {} = { x => x + 1 }
axu0cf80: Integer -> Integer ! {} = { x => x + 2 }
main: Integer -> Integer ! {} = { n => π(20) + axu0cf80(19) }`;
execute(build(collisions), 42);

// The two Unicode tables are independent of the caller's data. Repeated
// uses of a property register one private literal, even inside a class.
const unicodeMatch = String.raw`
Word = regex"\w+"
Ticket = regex"\w+-\d{2}"
sample: Ticket = "東京-٤٢"
kept: Ticket -> Text ! {} = { x => x }
main: Integer -> Integer ! {Terminal, Storage} = {
    n => {
        store(0, 42)
        let t = join("東京-", "٤٢")
        if kept(t) != sample { return 1 }
        if matches(t, regex"\W+") or not find(t, regex"\D\d\w$") { return 2 }
        if not matches("K🐝𐐀", regex"[\w][^\w][\D]") { return 3 }
        if not matches("", regex"[^\d]*") or find("", regex"\W") { return 4 }
        if matches("²", regex"\d") or not matches("²", regex"\D") { return 5 }
        if not matches("a𝟙", regex"[a-𝟘\d]+") { return 6 }
        if not matches("東京", regex"[^\W\d]+") { return 7 }
        if get(0) == 65 { let bad: Word = t; return line(bad) }
        return load(0)
    }
}`;
const matcher = build(unicodeMatch);
execute(matcher, 42);
execute(matcher, 70, '', 'A');
const repeated = Buffer.from(native(target, unicodeMatch));
const classLiteral = kind => text(sources.get('unicode-ranges.ax')).split('unicode' + kind + ':')[1].split('"')[1];
for (const [kind, shorthand] of [['Words', 'w'], ['Digits', 'd']]) {
    const table = classLiteral(kind);
    const once = Buffer.from(native(target,
        'main: Integer -> Integer ! {} = { n => { if matches("a", regex"\\' + shorthand + '") { return 1 }; return 0 } }'));
    assert(once.includes(table));
    assert(!once.includes(classLiteral(kind === 'Words' ? 'Digits' : 'Words')));
    assert.equal(repeated.indexOf(table), repeated.lastIndexOf(table));
    assert(repeated.includes(table));
    assert(!Buffer.from(native(target, asciiName)).includes(table));
}
for (const lang of ['cpp', 'swift', 'rust', 'typescript']) {
    const result = compiler.command(['gen', 'names.ax', '--to', lang], [['names.ax', collisions]]);
    assert.equal(result.status, 0, text(result.output).slice(0, 120));
    assert.match(text(result.output), /\baxu0cf80\(/);
    assert.match(text(result.output), /\baxu06178753063663830\(/);
}
// Source projections must decode complete scalars before quoting bytes.
// Only the generated provenance line depends on the original spelling.
for (const lang of ['cpp', 'swift', 'rust', 'typescript']) {
    const gen = literal => compiler.command(['gen', 'word.ax', '--to', lang, '--from', 'compact'],
        [['word.ax', 'sample(n: Integer) -> Text ! {} = "' + literal + '"\n']]);
    const body = literal => {
        const result = gen(literal);
        assert.equal(result.status, 0, lang + ' ' + text(result.output).slice(0, 100));
        return text(result.output).split('\n').slice(1).join('\n');
    };
    assert.equal(body('A\\u00E9\\u20ac\\ud83d\\udc1d9'), body('Aé€🐝9'), lang);
    assert.equal(body('\\u0009\\u000a\\u000d\\u0022\\u005c'), body('\\t\\n\\r\\"\\\\'), lang);
    for (const bad of ['\\u0000', '\\ud800', '\\udfff', '\\ud801\\u0032']) {
        assert.equal(gen(bad).status, 1, lang + ' accepted ' + bad);
    }
}

// An already completed subtree contributes its full height at every call.
// Defining the last caller first also exercises the explicit parent links.
for (const lang of ['cpp', 'swift']) {
    const gen = source => compiler.command(['gen', 'calls.ax', '--to', lang, '--from', 'compact'],
        [['calls.ax', source]]);
    const chain = Array.from({length: 512}, (_, i) =>
        'f' + i + '(x: Integer) -> Integer ! {} = ' + (i === 511 ? 'x' : 'f' + (i + 1) + '(x)') + '\n');
    for (const lines of [chain, [...chain].reverse()]) {
        const input = lines.join('');
        const result = gen(input);
        assert.equal(result.status, 0, text(result.output).slice(0, 150));
        const order = [...text(result.output).matchAll(/^(?:auto|public func) f(\d+)\(/gm)];
        assert.deepEqual(order.map(m => Number(m[1])), chain.map((_, i) => 511 - i));
        const caller = 'main(x: Integer) -> Integer ! {} = f511(x) + f0(x)\n';
        for (const source of [caller + input, input + caller]) {
            const denied = gen(source);
            assert.equal(denied.status, 1);
            assert.match(text(denied.output), /^axiomc [^\n]*exceeds 512 functions\n$/);
        }
    }
}
// A second C entry can be linked into a process that already defines main.
// All other bytes must agree, including every instruction and local symbol.
for (const arch of drivers) {
    const args = ['driver', '--target', arch, '--project', '.', 'statements.ax'];
    const actual = compiler.command(args, sources);
    assert.equal(actual.status, 0);
    same(actual.output, native(['driver','--target',arch,'--project',root,'statements.ax']), 'driver ' + arch);
    const prefix = arch.endsWith('macos') ? '_' : '';
    const entry = prefix + 'axiom_process';
    const assembly = text(actual.output);
    assert.deepEqual(assembly.match(/^\.globl .+$/gm), ['.globl ' + entry]);
    assert.equal(assembly.split('\n' + entry + ':\n').length, 2);
    const ordinary = assembly.replace('.globl ' + entry + '\n', '.globl ' + prefix + 'main\n')
        .replace('\n' + entry + ':\n', '\n' + prefix + 'main:\n');
    assert.equal(ordinary, text(compiler.compile(sources, 'statements.ax', arch)));
}
for (const arch of ['x86_64-linux-elf', 'aarch64-linux-elf', 'wasm32', 'other']) {
    const bad = compiler.command(['driver','--target',arch,'--project','.','absent.ax'], []);
    assert.equal(bad.status, 2);
    assert.match(text(bad.output), /^axiomc compile /);
}
const policy = readFileSync(join(root, '../crates/axiom-cli/src/commands.axiom'));
const commandArgs = ['gen','commands.axiom','--to','rust'];
const routes = compiler.command(commandArgs, [['commands.axiom', policy]]);
assert.equal(routes.status, 0);
same(routes.output, native(['gen',join(root,'../crates/axiom-cli/src/commands.axiom'),'--to','rust']), 'CLI policy');
assert.match(text(routes.output), /pub fn file_plan\(/);

// Check behavior separately from the generated Rust. No host or file I/O
// is needed to classify a request or to validate its operands.
const policyRoot = join(root, '../crates/axiom-cli');
const policyTest = 'tests/commands.ax';
const policyModule = compiler.compile(new Map([
    ['src/commands.axiom', policy],
    ['src/build.spec.axiom', planSource],
    [policyTest, readFileSync(join(policyRoot, policyTest))]
]), policyTest);
same(policyModule, native([...target, '--project', policyRoot, policyTest]), 'CLI test program');
execute(new WebAssembly.Module(policyModule), 0);

// Only the checked-in cases choose programs. Read their explicit imports
// from the same project on both hosts, without joining source fragments.
const projects = new Map([
    ['names', ['name-policy']],
    ['artifact', ['artifact-policy']],
    ['notation', ['src/notation-map.axiom']],
    ['planning', ['order-sample', 'parallel', 'combination-plan', 'round-access', 'reliability']],
    ['progression', ['number-grid']],
    ['frame', ['number-grid']],
    ['storage', ['host', 'storage-check']],
    ['extended', ['host', 'storage-check']],
    ['selection', ['list-reads']],
    ['arithmetic', []], ['arena', []], ['workspace-io', []],
]);
function sample(name) {
    assert(projects.has(name), 'unknown program ' + name);
    const entry = 'compiler/' + name + '-sample.ax';
    const base = dirname(root);
    const paths = [entry, ...projects.get(name).map(p => p.endsWith('.axiom') ? p : 'compiler/' + p + '.ax')];
    const files = new Map(paths.map(p => [p, readFileSync(join(base, p))]));
    const module = compiler.compile(files, entry);
    same(module, native([...target, '--project', base, entry]), entry + ' differs between hosts');
    return new WebAssembly.Module(module);
}
const vectors = runAxiom(build(readFileSync(join(root, 'conformance.ax'))));
assert.equal(vectors.status, 0);
const rows = text(vectors.output).split('\0');
assert.equal(rows.pop(), '');
assert.equal(rows.length, 54);
const programs = new Map();
for (const row of rows) {
    const [name, input, status, expected, extra] = row.split('|');
    assert.equal(extra, undefined, row);
    assert.match(status, /^\d+$/);
    if (!programs.has(name)) programs.set(name, sample(name));
    const workspace = name === 'workspace-io';
    execute(programs.get(name), Number(status), expected, input, workspace ? ['.'] : [],
        workspace ? new Map([['a', 'QRS'], ['d/z', '']]) : []);
}
assert.equal(programs.size, projects.size);
execute(build(readFileSync(join(root, 'list-identity.ax'), 'utf8')), 0);
const listReads = readFileSync(join(root, 'list-reads.ax'), 'utf8');
for (const language of ['typescript', 'rust', 'cpp', 'swift']) {
    const args = ['gen', 'list-reads.ax', '--to', language];
    const output = compiler.command(args, [['list-reads.ax', listReads]]);
    assert.equal(output.status, 0, text(output.output).slice(0, 140));
    same(output.output, native(['gen', join(root, 'list-reads.ax'), '--to', language]), language + ' list reads');
}
const arrow = 'main: Integer→Integer ! {Terminal} = { x => { line("→"); return 0 } }';
execute(build(arrow), 0, '→\n');
same(compiler.command(target, [], arrow).output, native(target, arrow.replace('→', '->')),
    'arrow spelling must not change code or quoted text');
const orderSource = readFileSync(join(root, 'order-sample.ax'), 'utf8');
for (const lang of ['typescript', 'cpp', 'swift', 'rust']) {
    const result = compiler.command(['gen', 'order-sample.ax', '--to', lang],
        new Map([['order-sample.ax', orderSource]]));
    assert.equal(result.status, 0, text(result.output).slice(0, 150));
    same(result.output, native(['gen',join(root,'order-sample.ax'),'--to',lang]), lang + ' operator emission');
    if (lang === 'rust' || lang === 'swift') assert(text(result.output).includes('for _ in '));
}
{
    const source = readFileSync(join(root, 'parallel.ax'));
    const cpp = compiler.command(['gen', 'parallel.ax', '--to', 'cpp'], [['parallel.ax', source]]);
    assert.equal(cpp.status, 0, text(cpp.output));
    same(cpp.output, readFileSync(join(root, '..', 'crates', 'axiom-core', 'src', 'parallel.cpp')), 'parallel.cpp');
}
const grids = readFileSync(join(root, 'grids.ax'));
const guards = compiler.command(['gen', 'grids.ax', '--to', 'typescript'], [['grids.ax', grids]]);
assert.equal(guards.status, 0, text(guards.output));
same(guards.output, native(['gen',join(root,'grids.ax'),'--to','typescript']), 'numeric guards');
const rounding = build(readFileSync(join(root, 'rounding.ax')));
execute(rounding, 0, '16 16 24 56 \n24 25\n');
// Regenerate without reading the formatter table. A source-only edit to
// this helper must affect the packed output before the compiler uses it.
const flow = compiler.command(['flow'], [], readFileSync(join(root,'portable/decimal.ax')));
assert.equal(flow.status, 0);
const pack = build(readFileSync(join(root,'portable/pack.ax')));
const packed = runAxiom(pack, [], [], flow.output);
assert.equal(packed.status, 0);
same(packed.output, sources.get('wasm-format.ax'), 'decimal formatter projection');
for (const bad of [text(flow.output).replace('\n15 2 ', '\n15 7 '),
                   text(flow.output).replace('\n11 302 1 ', '\n11 302 2 '), text(flow.output) + '1']) {
    assert.equal(runAxiom(pack, [], [], bad).status, 1);
}

// Read the actual fixed memory limits, not a second calculation of usage.
function pages(binary) {
    let p = 8;
    const leb = () => {
        let x = 0, scale = 1;
        for (let i = 0; i < 5 && p < binary.length; i++) {
            const c = binary[p++];
            x += (c & 127) * scale;
            if (c < 128) return x;
            scale *= 128;
        }
        assert.fail('unsigned section length');
    };
    while (p < binary.length) {
        const id = binary[p++], end = leb() + p;
        assert(end <= binary.length);
        if (id === 5) {
            assert.equal(leb(), 1);
            assert.equal(leb(), 1);
            const count = leb();
            assert.equal(leb(), count);
            assert.equal(p, end);
            return count;
        }
        p = end;
    }
    assert.fail('no memory section');
}

function example(body, limit, effects = 'Terminal') {
    const source = 'main: Integer -> Integer ! {' + effects + '} = { n => { ' + body + ' } }';
    const result = compiler.command(target, [], source);
    assert.equal(result.status, 0, result.status ? text(result.output) : '');
    same(result.output, native(target,source), body.slice(0,60));
    assert.equal(pages(result.output), limit, body.slice(0,60));
    const module = new WebAssembly.Module(result.output);
    assert.deepEqual(WebAssembly.Module.imports(module), WebAssembly.Module.imports(compiled));
    assert.deepEqual(WebAssembly.Module.exports(module), WebAssembly.Module.exports(compiled));
    return module;
}
execute(example('return 42', 0), 42);
execute(example('return count("abc")', 1), 3);
execute(example('store(1048575,55); return load(1048575)',128,'Storage'), 55);
execute(example('return decimal(3.5)',1), 0, '3.5');
execute(example('return count(join("ä","🦀"))',131), 6);
execute(example('let a: List(Integer) = [2,5]; let b = a + a; return b(3)',128), 5);
execute(example('let b = grid(2,2,1); return b[2,0]',144), 70);
execute(example('var b = grid(2,2,1); b[2,0] = 5; return 0',144), 70);
execute(example('let b = grid(1,1,5); return b[0,0]',144), 5);
execute(example('let b = grid(1048576,1,7); return b[1048575,0]',144), 7);
execute(example('let b = grid(1048576,1,7); var c = b; return width(c)',144), 70);
execute(example('let b = grid(-1,1,0); return width(b)',144), 70);
execute(example('var b = grid(2,2,1); b[-1,1] = 5; return 0',144), 70);
execute(example('var b = grid(2,2,1); b[0,2] = 5; return 0',144), 70);
execute(example('var a: List(Integer) = [1]; for i in 1..5 { a = a + a }; return count(a)',128), 32);
execute(example('var a: List(Integer) = [1]; for i in 1..19 { a = a + a }; return 0',128), 70);
const filledLists = build(readFileSync(join(root, 'elf/lists.ax'), 'utf8'));
execute(filledLists, 0);
for (const mode of 'ABCDE') execute(filledLists, 70, '', mode);
for (const n of [31, 32, 62, 63, 93, 94, 124, 125, 159, 1025]) {
    const calls = Array(n).fill('get(0)').join(',');
    const bytes = Array.from({ length: n }, (_, i) => i % 10).join('');
    execute(example(`let a: List(Integer) = [${calls}]; if count(a) != ${n} { return 1 }
        for i in 0..${n - 1} { if a(i) != 48 + i % 10 { return 2 } }
        if get(0) != -1 { return 3 }; return 0`,128), 0, '', bytes);
}
execute(example('var s = "a"; for i in 1..23 { s = join(s,s) }; return 0',131), 70);
execute(example('var s = ""; for i in 1..32769 { s = join(s,"") }; return 0',131), 70);
execute(example(`
    store(0, 42)
    store(1048575, 3)
    let text = join("🌱", "ä")
    let names: List(Text) = [text, "🌱ä"]
    let more = names + names
    var a = grid(2, 3, 1.25)
    let kept = a
    a[1,2] = 8.125
    if more(0) != more(3) or more(1) == join("🌱","a") { return 1 }
    if byteAt(more(2), 5) != 164 or kept[1,2] != 1.25 { return 2 }
    line(more(0))
    decimal(a[1,2])
    decimal(0.125)
    return load(0) + load(1048575)
`, 532, 'Terminal, Storage'), 45, '🌱ä\n8.1250.125');
execute(build(readFileSync(join(root,'lifetime-sample.ax'))), 0,'first reading\n10000800000\n');
const iterations = build(readFileSync(join(root,'lifetime-loop.ax')));
execute(iterations, 0, '504904750\n', '1');
execute(iterations, 0, '504936528\n', '2');
execute(iterations, 0, '5000250000\n', '3');
execute(iterations, 0, '5000250000\n', '4');
const nestedLoops = build(readFileSync(join(root, 'elf/loop.ax')));
execute(nestedLoops, 0, 'old\n', '1');
execute(nestedLoops, 0, 'kept\n', '2');
execute(nestedLoops, 70, '', '3');
// Six nested marks cross local index 127. A sibling must reuse the
// released slots without clobbering any outer counter or user local.
const levels = 8;
execute(build(`main: Integer -> Integer ! {} = { n => {
    var first = true
    ${'while first { '.repeat(levels)}
    let tmp = join("t", "mp")
    first = false
    if tmp != "tmp" { return 1 }
    ${'} '.repeat(levels)}
    for i in 1..40000 { let again = join("x", "y") }
    return 0
} }`), 0);

// Exact decimal halfway cases, with the last distinguishing digit more
// than 800 decimal places away. Changing either tie rule is observable.
const half = '1.00000000000000011102230246251565404236316680908203125';
const tiny = String(5n ** 1075n);
const cases = [
    ['0.0','0'], ['-0.0','-0'], ['1 / 3','0.33333333333333331'],
    ['1.7976931348623157e308','1.7976931348623157e+308'],
    ['2.2250738585072014e-308','2.2250738585072014e-308'],
    [half, '1'], [half + '0'.repeat(800) + '1','1.0000000000000002'],
    [tiny+'e-1075','0'], [tiny+'0'.repeat(99)+'1e-1175','4.9406564584124654e-324'],
    ['1e-99999999','0'], ['0e99999999','0'], ['9007199254740993.0','9007199254740992'],
    ['min(-0.0,0.0)','-0'], ['max(-0.0,0.0)','0'],
    ['round(-2.5)','-2'], ['floor(-0.25)','-1'], ['abs(ceil(-2.75))','2'],
    ['sqrt(2)','1.4142135623730951'], ['1.0e-5','1.0000000000000001e-05']
];
execute(example(cases.map(([n])=>'decimal('+n+'); put(10)').join('\n')+'\nreturn 0',1),
    0,cases.map(([,s])=>s+'\n').join(''));
for (const bad of ['1e99999', '1e308 * 10', 'sqrt(-1.0)', '1 / 0', '0 / 0']) {
    execute(example('if n == 1 { return decimal('+bad+') }; return 0',1), 0);
    execute(example('put(65); decimal('+bad+'); return 3',1), 70, 'A');
}
console.log(checks + ' WebAssembly program executions passed. Compiler rebuild, live buffers and all four assembly and two Linux executable targets passed.');
