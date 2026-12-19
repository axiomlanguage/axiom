// Run the actual generated module, including the compiler. Only the
// small programs embedded here and trusted compiler sources are run.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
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
for (const platform of ['x86_64-linux','aarch64-linux','arm64-macos','x86_64-macos','x86_64-linux-elf','aarch64-linux-elf']) {
    const expected = native(['compile', '--target', platform, '--project', root, 'statements.ax']);
    same(compiler.compile(sources, 'statements.ax', platform), expected, platform);
}

// Only source files enter the module. The existing target files serve
// as independent references after generation has finished.
function rust(args, input, expected) {
    const {status, output} = compiler.command(['gen', ...args], input);
    assert.equal(status, 0, text(output).slice(0, 200));
    same(output, readFileSync(join(root, '..', 'crates', expected)), expected);
}
for (const name of ['import-policy', 'diagnostic-policy', 'implementation-policy', 'number-grid']) {
    const file = name === 'implementation-policy' ? name + '.axiom' : name + '.ax';
    const source = sources.get(file) ?? readFileSync(join(root, '..', 'src', file));
    rust([file, '--to', 'rust'], new Map([[file, source]]), 'axiom-core/src/' + name.replace('-', '_') + '.rs');
}
for (const [name, host, files] of [
    ['layout', 'format-input.ax', ['host.ax', 'format-input.ax', 'layout.ax']],
    ['doc_scanner', 'doc-input.ax', ['host.ax', 'doc-input.ax', 'doc-scanner.ax', 'source-scanner.ax']],
    ['resolution', 'resolution-input.ax', ['host.ax', 'resolution-types.ax', 'resolution-input.ax', 'resolution.ax']],
    ['domain_reader', 'domain-input.ax', ['host.ax', 'domain-input.ax', 'domain-reader.ax']],
    ['body_reader', 'body-input.ax', ['host.ax', 'expression-order.ax', 'body-types.ax', 'body-input.ax', 'body-reader.ax']],
    ['import_reader', 'import-input.ax', ['host.ax', 'import-types.ax', 'import-input.ax', 'import-reader.ax']],
    ['declaration_shapes', 'declaration-input.ax', ['host.ax', 'declaration-types.ax', 'declaration-input.ax', 'declaration-shapes.ax', 'document-walk.ax']],
]) {
    rust(['--to', 'rust', '--interface', host, '--units', ...files],
        new Map(files.map(file => [file, sources.get(file)])), 'axiom-core/src/' + name + '.rs');
}
const setup = 'setup.spec.axiom';
rust(['--to', 'rust', '--project', '.', setup],
    new Map([[setup, readFileSync(join(root, '..', 'crates', 'axiom-cli', 'src', setup))]]), 'axiom-cli/src/setup_flow.rs');
console.log('WebAssembly reproduced all twelve Rust modules.');

const edited = new Map(sources);
edited.set('statements.ax', text(sources.get('statements.ax')).replace('Native contracts and bodies checked.', 'Rebuilt reader.'));
const replacement = await createAxiom(compiler.compile(edited, 'statements.ax'));
assert.equal(text(replacement.command(['check'], [], 'main: Integer -> Integer ! {} = { x => 0 }').output), 'Rebuilt reader.\n');
same(replacement.compile(sources, 'statements.ax'), binary, 'removing an edit restores original compiler');

const files = new Map([['a.ax', 'import { T } from "./d/../b.ax"\nuses T\n'],
    ['b.ax', 'T\n'], ['d', null]]);
assert(compiler.workspace(files, ['a.ax']).complete);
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
// A second C entry can be linked into a process that already defines main.
// All other bytes must agree, including every instruction and local symbol.
for (const arch of ['x86_64-linux', 'aarch64-linux', 'x86_64-macos', 'arm64-macos']) {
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
    [policyTest, readFileSync(join(policyRoot, policyTest))]
]), policyTest);
same(policyModule, native([...target, '--project', policyRoot, policyTest]), 'CLI test program');
execute(new WebAssembly.Module(policyModule), 0);

execute(build(readFileSync(join(root, '../src/notation-map.axiom'), 'utf8') + `
main: Integer -> Integer ! {} = {
    unused => {
        let moves: List(Move) = [
            Move(fromStart: 1, fromEnd: 3, toStart: 2, toEnd: 10),
            Move(fromStart: 5, fromEnd: 8, toStart: 12, toEnd: 13)
        ]
        if mapPosition(moves, 0, false) != 0 or mapPosition(moves, 1, false) != 2 { return 1 }
        if mapPosition(moves, 4, false) != 11 or mapPosition(moves, 7, false) != 13 { return 2 }
        if mapPosition(moves, 8, true) != 3 or mapPosition(moves, 14, true) != 9 { return 3 }
        return 0
    }
}`), 0);
const listReads = readFileSync(join(root, 'list-reads.ax'), 'utf8');
for (const language of ['typescript', 'rust', 'cpp', 'swift']) {
    const args = ['gen', 'list-reads.ax', '--to', language];
    const output = compiler.command(args, [['list-reads.ax', listReads]]);
    assert.equal(output.status, 0, text(output.output).slice(0, 140));
    same(output.output, native(['gen', join(root, 'list-reads.ax'), '--to', language]), language + ' list reads');
}
const selection = build(listReads + `
main: Integer -> Integer ! {Terminal} = {
    unused => {
        let rows: List(List(Integer)) = [[11, 19], [], [37, 42]]
        let flags: List(Bool) = [false, true]
        let readings: List(Number) = [0.5, 10.25]
        if rowSize(rows, 1) != 0 or not readFlag(flags, 1) { return 1 }
        if readNumber(readings, 1) != 10.25 or byIndex(rows(0), 1) != 19 { return 2 }
        let mode = get(0)
        if mode == 97 { return rowValue(rows, 2, 1) }
        if mode == 98 { return rowValue(rows, 1, 0) }
        if mode == 99 { return rowValue(rows, 2, -1) }
        if mode == 100 { return rowValue(rows, 3, 0) }
        return rowValue(rows, 0, 2)
    }
}`);
execute(selection, 42, '', 'a');
for (const input of ['b', 'c', 'd', 'e']) execute(selection, 70, '', input);
const arrow = 'main: Integer→Integer ! {Terminal} = { x => { line("→"); return 0 } }';
execute(build(arrow), 0, '→\n');
same(compiler.command(target, [], arrow).output, native(target, arrow.replace('→', '->')),
    'arrow spelling must not change code or quoted text');
const orderSource = readFileSync(join(root, 'order-sample.ax'), 'utf8');
const tsOrder = compiler.command(['gen', 'order-sample.ax', '--to', 'typescript'],
    new Map([['order-sample.ax',orderSource]]));
assert.equal(tsOrder.status, 0);
same(tsOrder.output, native(['gen',join(root,'order-sample.ax'),'--to','typescript']), 'operator emission');
execute(build(orderSource + `
main: Integer -> Integer ! {} = {
    x => {
        if residue(-7, -3) != 2 or subtract(5) != 7 { return 1 }
        if not guarded(0) or not guarded(-3) or guarded(3) { return 2 }
        if false and residue(1, 0) == 0 { return 3 }
        return 0
    }
}`), 0);
const grids = readFileSync(join(root, 'grids.ax'));
const guards = compiler.command(['gen', 'grids.ax', '--to', 'typescript'], [['grids.ax', grids]]);
assert.equal(guards.status, 0, text(guards.output));
same(guards.output, native(['gen',join(root,'grids.ax'),'--to','typescript']), 'numeric guards');
execute(build(text(sources.get('number-grid.ax')) + `
main: Integer -> Integer ! {} = {
    unused => {
        let largest = 9223372036854775807
        if gridProduct(largest - 1, largest - 1, largest) != 1 { return 1 }
        let a = NumberGrid(edges: 3, low: 1, high: 100, stride: 4, origin: 1, unit: 1)
        let b = NumberGrid(edges: 3, low: 3, high: 100, stride: 6, origin: 3, unit: 1)
        let both = gridMeet(a, b)
        if both.edges != 3 or gridFirst(both) != 9 or both.stride != 12 { return 2 }
        return 0
    }
}`), 0);
const rounding = build(readFileSync(join(root, 'rounding.ax')));
execute(rounding, 0, '16 16 24 56 \n24 25\n');
const arithmetic = build(`
main: Integer -> Integer ! {Terminal} = {
    x => {
        let command = get(0)
        let upper = 9223372036854775807
        let lower = -9223372036854775808
        if command == 65 { return upper + 1 }
        if command == 66 { return lower - 1 }
        if command == 67 { return lower * -1 }
        if command == 68 { return quotient(lower, -1) }
        if command == 69 { return lower % -1 }
        if command == 70 { return quotient(lower, 0) }
        if command == 71 { return lower % 0 }
        if command == 72 { return -lower }
        if command == 73 { return abs(lower) }
        if command == 74 { return 4611686018427387904 * 2 }
        if command == 75 { return -1 * lower }
        if command == 76 { return put(-1) }
        if command == 77 { return put(256) }
        decimal(lower * 1)
        put(32)
        decimal(upper + 0)
        put(32)
        decimal(-1 % lower)
        put(32)
        decimal(-7 % -3)
        put(32)
        decimal(-7 % 3)
        put(32)
        decimal(quotient(-8, 3))
        if abs(4) != 4 or abs(-4) != 4 or min(8, -7) != -7 or max(-3, 2) != 2 { return 1 }
        return 0
    }
}`);
execute(arithmetic, 0, '-9223372036854775808 9223372036854775807 9223372036854775807 2 2 -2');
for (const key of 'ABCDEFGHIJKLM') execute(arithmetic, 70, '', key);

for (const count of [1048576, 2097152]) {
    const memory = build(`
effect ExtendedStorage
main: Integer -> Integer ! {Terminal, Storage${count > 1048576 ? ', ExtendedStorage' : ''}} = {
    x => {
        let n = ${count}
        let key = get(0)
        if key == 65 { return load(-1) }
        if key == 66 { return load(n) }
        if key == 67 { return store(n, 1) }
        if key == 68 { return store(4294967296, 1) }
        if key == 69 { return load(9223372036854775807) }
        if load(0) != 0 or load(n-1) != 0 { return 1 }
        store(0, 10)
        store(n-1, 12)
        return load(0) + load(n-1)
    }
}`);
    execute(memory,22);
    execute(memory,22);
    for (const key of 'ABCDE') execute(memory,70,'',key);
}

const arena = build(`
step: Integer -> Integer ! {} = {
    n => {
        let values = [n, n+1]
        return values(1)
    }
}
main: Integer -> Integer ! {Terminal} = {
    x => {
        let key = get(0)
        let list = [7, 9]
        if key == 65 { return list(-1) }
        if key == 66 { return list(2) }
        if key == 67 { return byteAt("é", 2) }
        if key == 68 { return byteAt("", 0) }
        if key == 69 { return byteAt("ab", -1) }
        var n = 0
        while n < 40000 { n = step(n) }
        line("🐝")
        decimal(count("é"))
        return list(0) + list(1)
    }
}`);
execute(arena,16,'🐝\n2');
for (const key of 'ABCDE') execute(arena,70,'',key);
const frames = build(`
down: Integer -> Integer ! {} = {
    n => {
        if n == 0 { return 5 }
        return down(n-1)
    }
}
main: Integer -> Integer ! {Terminal} = {
    n => {
        if get(0) == 65 { return down(511) }
        return down(510)
    }
}`);
execute(frames,5);
execute(frames,70,'','A');
const io = build(`
main: Integer -> Integer ! {Terminal, Storage, Files, Process} = {
    x => {
        if argumentByte(1, 2) != -1 or argumentByte(2, 0) != -2 { return 1 }
        store(0, 97)
        if workspaceInput(1, 0, 1) != 1 or get(0) != 81 { return 2 }
        store(0, 100)
        if workspaceDirectory(1, 0, 1) != 1 or get(0) != 82 { return 3 }
        if workspaceInput(1, 0, 1) != 0 or get(0) != 83 { return 4 }
        if workspaceInput(1, -1, 1) != 0 or workspaceInput(1, 1048575, 2) != 0 { return 5 }
        if workspaceInput(1, 0, 0) != 0 or workspaceInput(1, 0, 4096) != 0 { return 6 }
        store(0, 256)
        if workspaceInput(1, 0, 1) != 0 or get(0) != -1 { return 7 }
        return stop(8)
    }
}`);
execute(io,8,'','',['.'],new Map([['a','QRS'],['d/z','']]));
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
execute(build(`main: Integer -> Integer ! {} = {
    n in Integer => {
        var original = grid(2, 2, 3)
        let cells: List(Grid(Integer)) = [original]
        original[0, 0] = 7
        var copy = cells(0)
        copy[0, 0] = 9
        return cells(0)[0, 0]
    }
}`), 3);
execute(example('let b = grid(2,2,1); return b[2,0]',144), 70);
execute(example('var b = grid(2,2,1); b[2,0] = 5; return 0',144), 70);
execute(example('let b = grid(1,1,5); return b[0,0]',144), 5);
execute(example('let b = grid(1048576,1,7); return b[1048575,0]',144), 7);
execute(example('let b = grid(1048576,1,7); var c = b; return width(c)',144), 70);
execute(example('let b = grid(-1,1,0); return width(b)',144), 70);
execute(example('var b = grid(2,2,1); b[-1,1] = 5; return 0',144), 70);
execute(example('var b = grid(2,2,1); b[0,2] = 5; return 0',144), 70);
execute(example('var a: List(Integer) = [1]; for i in 1..5 { a = a + a }; return 0',128), 70);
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
