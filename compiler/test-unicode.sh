#!/usr/bin/env bash
# Usage: test-unicode.sh axiomc directory-with-the-four-UCD-files scratch
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
d=$(mktemp -d "$3/axiom-unicode.XXXXXXXX")
d=$(cd "$d" && pwd)
export LC_ALL=C TMPDIR="$d"
(
    cd "$2"
    if command -v sha256sum >/dev/null; then
        sha256sum -c "$here/unicode-data.sha256"
    else
        shasum -a 256 -c "$here/unicode-data.sha256"
    fi
)
cat "$2"/{DerivedGeneralCategory,DerivedCoreProperties,PropList,UnicodeData}.txt > "$d/input"
"$1" compile --project "$here" unicode-source.ax > "$d/table.s"
"${CC:-cc}" -o "$d/table" "$d/table.s"
generate() {
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$d/table"
}
generate < "$d/input" > "$d/output"
cmp "$here/unicode-ranges.ax" "$d/output"

reject() {
    local status=0
    generate < "$d/bad" > "$d/partial" || status=$?
    [[ $status == 1 && ! -s $d/partial ]]
}
for edit in '1s/16[.]0[.]0/15.0.0/' '/^# EOF$/d' '/^0041.*; Lu /p' \
    's/^0041[.][.]005A/005A..0041/' 's/^0041[.][.]005A/004X..005A/' \
    's/^0041[.][.]005A/D800..D819/' 's/^0041[.][.]005A/110000..110019/' \
    '/; Join_Control /d' '/; Lowercase /d' '/; Case_Ignorable /d' \
    's/^0041;LATIN.*0061;$/0041;LATIN CAPITAL LETTER A;Lu;0;L;;;;;N;;;;D800;/' \
    's/^0042;LATIN CAPITAL LETTER B/0041;LATIN CAPITAL LETTER B/' \
    's/^0041;LATIN.*0061;$/0041;Lu;0061;/' '/^10FFFD;/d'; do
    sed "$edit" "$d/input" > "$d/bad"
    reject
done
{ cat "$d/input"; printf X; } > "$d/bad"
reject
{ head -1 "$d/input"; printf '#%1024s\n' ''; tail -n +2 "$d/input"; } > "$d/bad"
reject
echo "Unicode tables reproduced and sixteen bad inputs rejected before output."

# Give the portable build only the Axiom sources, library files and
# authenticated UCD input. Compare with the native build afterwards.
"$1" compile --target wasm32 --project "$here" statements.ax > "$d/reference.wasm"
(
    cd "$here"
    node --input-type=module - "$d" <<'JS'
import assert from 'node:assert/strict';
import { readFileSync as read, readdirSync as list } from 'node:fs';
import { createAxiom } from './wasm-host.mjs';
import { checkedSeed, rebuild } from './bootstrap.mjs';

const dir = process.argv[2];
const seed = await createAxiom(checkedSeed());
const files = new Map(['host.ax', 'unicode-source.ax', 'library-source.ax'].map(n => [n, read(n)]));
const libs = new Map(list('../lib').filter(n => n.endsWith('.axiom')).sort().map(n => [n, read('../lib/' + n)]));
const generator = name => createAxiom(seed.compile(files, name));
const unicode = (await generator('unicode-source.ax')).command([], new Map(), read(dir + '/input'));
const library = (await generator('library-source.ax')).command([...libs.keys()], libs);
assert.equal(unicode.status, 0);
assert.equal(library.status, 0);
const formatter = (await createAxiom(seed.command(['compile','--target','wasm32'], [], read('portable/pack.ax')).output))
    .command([], [], seed.command(['flow'], [], read('portable/decimal.ax')).output);
assert.equal(formatter.status, 0);
files.set('wasm-format.ax', formatter.output);
files.set('unicode-ranges.ax', unicode.output);
files.set('embedded.ax', library.output);
for (const name of list('.')) {
    if (name.endsWith('.ax') && !files.has(name)) files.set(name, read(name));
}
const { binary } = await rebuild(seed, files);
assert(read('wasm-format.ax').equals(formatter.output));
assert(read('unicode-ranges.ax').equals(unicode.output));
assert(read('embedded.ax').equals(library.output));
assert(binary.equals(read(dir + '/reference.wasm')));
console.log('Portable rebuild without generated inputs matches the native compiler.');

// Counts alone cannot detect swapping two equally sized ranges. Decode the
// actual literals and compare each property with the input, scalar by scalar.
const rows = read(dir + '/input', 'utf8').split('\n');
const tables = new Map([...read('unicode-ranges.ax', 'ascii').matchAll(
    /^unicode(\w+):[^\n]+\n[^\n]+\n +return "([0-Y]+)"$/gm
)].map(([, key, data]) => [key, data]));
function pairs(name) {
    const data = tables.get(name);
    assert(data && data.length % 8 === 0, name);
    const number = text => [...text].reduce((x, d) => 42 * x + d.charCodeAt(0) - 48, 0);
    return data.match(/.{8}/g).map(s => [number(s.slice(0, 4)), number(s.slice(4))]);
}
for (const property of ['Uppercase', 'Lowercase', 'Alphabetic', 'Cased', 'Case_Ignorable']) {
    const expected = Buffer.alloc(0x110000);
    for (const line of rows) {
        const match = /^([0-9A-F]+)(?:\.\.([0-9A-F]+))?\s*; (\w+)\s/.exec(line);
        if (match?.[3] === property) {
            expected.fill(1, parseInt(match[1], 16), 1 + parseInt(match[2] ?? match[1], 16));
        }
    }
    const actual = Buffer.alloc(expected.length);
    for (const [lo, hi] of pairs(property.replace('Case_', ''))) actual.fill(1, lo, hi + 1);
    assert(actual.equals(expected), property);
}
const lower = rows.map(line => line.split(';')).filter(fields => fields.length === 15 && fields[13])
    .map(fields => [parseInt(fields[0], 16), parseInt(fields[13], 16)]);
const runs = pairs('LowerMap');
assert.equal(runs.length, 2 * 187);
const expanded = [];
for (let i = 0; i < runs.length; i += 2) {
    const [first, last] = runs[i];
    const [value, step] = runs[i + 1];
    assert((step === 1 || step === 2) && first <= last && (last - first) % step === 0);
    for (let c = first; c <= last; c += step) expanded.push([c, value + c - first]);
}
assert.deepEqual(expanded, lower);
console.log('All five character properties and', lower.length, 'lowercase mappings match the UCD.');

// The pinned UCD is an independent source of all legal continuations.
// Build one long name. Its declaration and use cross packed words at
// different alignments. No host Unicode library supplies the classes.
const chars = [];
for (const line of rows) {
    const range = /^([0-9A-F]+)(?:\.\.([0-9A-F]+))?\s*; (?:L[ultmo]|N[dlo])\s/.exec(line);
    if (!range) continue;
    for (let n = parseInt(range[1], 16); n <= parseInt(range[2] ?? range[1], 16); ++n) {
        chars.push(String.fromCodePoint(n));
    }
}
assert(chars.length > 140000 && new Set(chars).size === chars.length);
const name = '_' + chars.join('');
const program = id => 'main: Integer -> Integer ! {} = { ' + id + ' => ' + id + ' + 42 }';
const tool = await createAxiom(binary);
// Replace only the entry in a private copy of the project. Execute the
// production lookup, including the gaps inside alternating runs.
const probe = new Map(files);
const entry = read('statements.ax', 'utf8').split('\nmain: Integer ->')[0];
probe.set('statements.ax', `import { wordSimpleLower } from "./word-input.ax"
${entry}
main: Integer -> Integer ! {Terminal, Storage, Process, Files, ExtendedStorage} = {
    unused => {
        for c in 0..1114111 {
            let lower = wordSimpleLower(c)
            if lower != c {
                decimal(c)
                put(32)
                decimal(lower)
                put(10)
            }
        }
        return 0
    }
}
`);
const lookup = await createAxiom(tool.compile(probe, 'statements.ax'));
const found = lookup.command([], []);
assert.equal(found.status, 0);
assert.equal(Buffer.from(found.output).toString(), lower.map(([k,v]) => k + ' ' + v + '\n').join(''));
console.log('The Axiom lookup agrees at every code point.');

// Partition the input independently of the generator and its packed
// tables. A full match with a repeated class must hold at every scalar.
const kinds = Buffer.alloc(0x110000);
for (const line of rows) {
    const m = /^([0-9A-F]+)(?:\.\.([0-9A-F]+))?\s*; (Alphabetic|Mn|Mc|Me|Pc|Join_Control|Nd)\s/.exec(line);
    if (!m) continue;
    for (let n = parseInt(m[1], 16); n <= parseInt(m[2] ?? m[1], 16); ++n) {
        kinds[n] = Math.max(kinds[n], m[3] === 'Nd' ? 2 : 1);
    }
}
const groups = [[], [], []];
for (let n = 1; n < kinds.length; ++n) {
    if (n < 0xd800 || n > 0xdfff) groups[kinds[n]].push(String.fromCodePoint(n));
}
assert.equal(groups[2].length, 760);
assert.equal(groups[1].length + groups[2].length, 144667);
for (const [band, group] of groups.entries()) {
    const word = band === 0 ? 'W' : 'w';
    const digit = band === 2 ? 'd' : 'D';
    for (let i = 0; i < group.length; i += 64000) {
        // Spell every UTF-16 unit separately, including the halves of
        // supplementary scalars. Only controls and delimiters require
        // escaping in the independent UTF-8 reference program.
        const raw = group.slice(i, i + 64000).join('');
        const unit = c => '\\u' + c.charCodeAt(0).toString(16).padStart(4, '0');
        const part = raw.replace(/[\x01-\x1f"\\]/g, unit);
        const test = `main: Integer -> Integer ! {} = { unused => {
            let t = "${part}"
            if not matches(t, regex"\\${word}+") { return 1 }
            if not matches(t, regex"\\${digit}+") { return 2 }
            return 42
        } }`;
        const bytes = tool.command(['compile','--target','wasm32'], [], test);
        assert.equal(bytes.status, 0, bytes.status ? Buffer.from(bytes.output).toString() : '');
        const escaped = test.replace(part, () => raw.replace(/[\s\S]/g, unit));
        const other = tool.command(['compile','--target','wasm32'], [], escaped);
        assert.equal(other.status, 0, other.status ? Buffer.from(other.output).toString() : '');
        assert.deepEqual(other.output, bytes.output, 'escaped group ' + band + ' at ' + i);
        const run = (await createAxiom(bytes.output)).command([], []);
        assert.equal(run.status, 42, 'band ' + band + ' starting at index ' + i);
    }
}
console.log('Escaped and UTF-8 programs match byte for byte for every nonzero scalar.');
console.log('Compiled word and decimal classes agree on all 1,112,063 nonzero Unicode scalars.');
const emit = id => {
    const result = tool.command(['compile','--target','wasm32'], [], program(id));
    assert.equal(result.status, 0, result.status ? Buffer.from(result.output).toString() : '');
    return result.output;
};
assert.deepEqual(emit(name), emit('x'));
console.log(chars.length, 'Unicode letters and numbers compiled in a single name.');
JS
)
