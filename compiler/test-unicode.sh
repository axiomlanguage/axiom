#!/usr/bin/env bash
# Usage: test-unicode.sh axiomc directory-with-the-three-UCD-files scratch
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
cat "$2"/{DerivedGeneralCategory,DerivedCoreProperties,PropList}.txt > "$d/input"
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
    '/; Join_Control /d'; do
    sed "$edit" "$d/input" > "$d/bad"
    reject
done
{ cat "$d/input"; printf X; } > "$d/bad"
reject
{ head -1 "$d/input"; printf '#%1024s\n' ''; tail -n +2 "$d/input"; } > "$d/bad"
reject
echo "Unicode tables reproduced and ten bad inputs rejected before output."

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
JS
)
