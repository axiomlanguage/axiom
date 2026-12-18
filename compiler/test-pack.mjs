// Regenerate the bootstrap inputs from the repository in WebAssembly.
// The full compiler below also checks the reduced programs independently.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { runAxiom } from './wasm-host.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const [tool, original, out] = process.argv.slice(2);
const native = (args, input) => execFileSync(resolve(tool), args, { input, maxBuffer: 64 << 20 });
const read = name => readFileSync(join(here, name), 'utf8');
const pack = new WebAssembly.Module(native(['compile', '--target', 'wasm32', join(here, 'pack.ax')]));
function request(mode, input, expected = 0) {
    const { status, output } = runAxiom(pack, [mode], [], input, { throwTraps: true });
    assert.equal(status, expected, mode + ' on ' + input.length + ' bytes');
    if (expected) assert.equal(output.length, 0, 'no partial result');
    return Buffer.from(output).toString('utf8');
}

const units = read('units.txt').trimEnd().split('\n').map(read);
const full = request('join', units.join('\0') + '\0');
assert.equal(full, readFileSync(original, 'utf8'));
const entry = read('stream-entry.ax');
const pair = (source, start = entry) => source + '\0' + start;
const input = pair(full);
const small = request('small', input);
const wide = request('extended', input);
for (const [mode, source] of [['small', small], ['extended', wide]]) {
    assert(Buffer.byteLength(source) <= 939996);
    assert.match(source, /^compileBodies: /m);
    assert.match(source, /^verifyCode: /m);
    assert.doesNotMatch(source, /^(command|libraryBytes|emitWasm|generateRust|workspace|generateTypescript): /m);
    assert.equal(source.match(/^main: /gm).length, 1);
    native(['check'], source);
    writeFileSync(join(out, mode + '.ax'), source);
}
assert.match(small, /let slot = 350000 \+ 3 \* label/);
assert.match(wide, /let slot = 2048 \+ 3 \* label/);
for (const [source, base] of [[small, 1024], [wide, 1552000]]) {
    assert(source.includes(`return quotient(load(${base} + index), scale) % 256`));
    assert(source.includes(`let cell = ${base} + index`));
    assert(source.includes(`var cell = ${base} + quotient(first - 1024, 5)`));
}
const windowBase = 'let cell = 1552000 + index';
request('small', pair(full.replace(windowBase, 'let cell = 1552001 + index')), 65);
request('small', pair(full.replace(windowBase, 'let cell = 1552000 + 1552000 + index')), 65);

// Both names hash to 15363 in the packer. One is dead at first.
// Then introduce a forward edge, a cycle and a path back to probe160.
const leaf = 'probe160: Integer -> Integer ! {} = { n => n }\n';
const other = 'probe209: Integer -> Integer ! {} = { n => n }\n';
const body = entry.replace('vocabulary(0)', 'probe160(0)\n        vocabulary(0)');
const first = request('extended', pair(full + other + leaf, body));
assert(first.includes(leaf));
assert(!first.includes(other));
const cycle = leaf.replace('=> n', '=> { if n == 0 { return 0 }; return probe209(n - 1) }');
const back = other.replace('=> n', '=> probe160(n)');
const both = request('extended', pair(full + back + cycle, body));
assert(both.includes(back + cycle), 'definition order must survive traversal');
native(['check'], both);
const quoted = entry.replace('vocabulary(0)', '// probe209(0)\n        if count("probe160") == 0 { return 3 }\n        vocabulary(0)');
const neither = request('extended', pair(full + leaf + other, quoted));
assert.doesNotMatch(neither, /^probe(160|209):/m);
request('small', pair(full + leaf + leaf), 65);
request('small', pair(full.replace('2048 + 3 * label', '2049 + 3 * label')), 65);
request('small', pair(full.replace('2048 + 3 * label', '2048 + 2048 + 3 * label')), 65);
request('small', pair(full + leaf.replace('=> n', '=> """n"""')), 65);
request('extended', pair(full, entry.replace('main:', 'other:')), 65);
request('small', full, 65);
const excess = Array.from({ length: 8192 }, (_, n) => 'extra' + n + ': Integer -> Integer ! {} = { n => n }\n');
request('small', pair(full + excess.join('')), 65);

const text = 'title = """\nimport this line as text\n"""\n';
assert.equal(request('join', 'host\n\0import { x } from "./host.ax"\n' + text + '\0'), 'host\n' + text);
request('join', 'missing newline\0', 65);
request('join', 'missing terminator\n', 65);
request('join', 'x'.repeat(2400000), 65);
request('small-extra', '', 2);
const linux = 'AxCells:\n    .zero 8388608\n';
const apple = '.zerofill __DATA,__bss,AxCells,16777216,3\n';
assert.equal(request('allocation', linux), '8388608');
assert.equal(request('allocation', apple), '16777216');
for (const bad of ['', linux + apple, linux + linux, 'AxCells:\n' + apple, apple.replace('16777216', '65536')]) {
    request('allocation', bad, 65);
}
console.log('Axiom packer reproduced the full source and checked both reduced programs. Collisions, cycles, bounds and damaged layouts passed.');
