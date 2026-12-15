#!/usr/bin/env bash
# Exercise a cold checkout and an editor cache in an isolated copy.
# No Rust host, installed CLI, package tree or prior editor output.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
d=$(mktemp -d "$2/axiom-seed.XXXXXXXX")
d=$(cd "$d" && pwd)
export TMPDIR="$d"
unset AXIOMC_SEED
"$1" compile --target wasm32 --project "$here" statements.ax > "$d/reference.wasm"
mkdir "$d"/{compiler,scripts,unused}
cp "$here"/{seed.wasm,seed.sha256,bootstrap.mjs,wasm-host.mjs,build-portable.mjs,build.sh,build-project.sh,units.txt,pack.ax,stream-entry.ax} "$d/compiler/"
while IFS= read -r file; do cp "$here/$file" "$d/compiler/"; done < "$here/units.txt"
cp "$here/../scripts/build-readers.mjs" "$d/scripts/"
cd "$d"
for tool in cargo rustc rustup axiom axiomc npm npx; do
    printf '#!/bin/sh\necho "$0" >> "%s/used"\nexit 99\n' "$d" > "unused/$tool"
    chmod +x "unused/$tool"
done
export PATH="$d/unused:$PATH"
expect_failure() {
    if "$@" > "$d/stdout" 2> "$d/stderr"; then
        echo "Unexpected success: $*" >&2
        exit 1
    fi
}

compiler/build.sh --wasm-seed result
cmp result/seed.wasm reference.wasm
# A target rename must reach the portable build without editing the host.
# Keep its ordinal and mode. The seed still knows only the old spelling.
sed 's/x86_64-linux-elf/x86_64-linux-image/g' "$here/command.ax" > compiler/command.ax
node compiler/build-portable.mjs result/seed.wasm renamed > renamed.log
grep -Eq '^[0-9a-f]{64} x86_64-linux-image [1-9][0-9]*$' renamed.log
if grep -Fq ' x86_64-linux-elf ' renamed.log; then exit 1; fi
cp "$here/command.ax" compiler/command.ax
compiler/build.sh joined
joined/axiomc compile --target wasm32 --project compiler statements.ax | cmp - reference.wasm
cp joined/axiomc saved-compiler
mv compiler/pack.ax pack.saved
expect_failure compiler/build.sh joined
cmp joined/axiomc saved-compiler
mv pack.saved compiler/pack.ax
expect_failure compiler/build.sh --wasm-seed compiler
AXIOMC_SEED="$d/result/seed.wasm" expect_failure compiler/build.sh --wasm-seed result
cmp result/seed.wasm reference.wasm
# Run the entire Linux bootstrap without a host assembler or linker.
# Also check that an interrupted later generation preserves the result.
case "$(uname -s)-$(uname -m)" in
    Linux-x86_64|Linux-aarch64)
        export AXIOM_TARGET="$(uname -m)-linux-elf"
        CC="$d/absent" HOST_CC="$d/absent" compiler/build-project.sh direct
        test ! -e direct/axiomc.s
        direct/axiomc compile --target "$AXIOM_TARGET" --project compiler statements.ax | cmp - direct/axiomc
        cp direct/axiomc saved-image
        AXIOM_RUNNER=false expect_failure compiler/build-project.sh direct
        cmp saved-image direct/axiomc
        unset AXIOM_TARGET
        ;;
esac
mv compiler/units.txt units.txt
compiler/build-project.sh graph
graph/axiomc compile --target wasm32 --project compiler statements.ax | cmp - reference.wasm
mv units.txt compiler/
node scripts/build-readers.mjs
cache=target/axiom-readers/axiomc.wasm
cmp "$cache" reference.wasm
cp out/src/readers.js saved
printf 'broken cache' > "$cache"
node scripts/build-readers.mjs
cmp "$cache" reference.wasm
cmp out/src/readers.js saved

# This change affects the generated module only in the second generation.
# A cache hit, copying the seed or comparing the wrong stages will fail.
sed 's/store(190005, pages)/store(190005, pages + 1)/g' "$here/wasm.ax" > compiler/wasm.ax
sed 's/Native contracts and bodies checked[.]/Checked by rebuilt Axiom./' \
    "$here/statements.ax" > compiler/statements.ax
node scripts/build-readers.mjs
node --input-type=module <<'JS'
import assert from 'node:assert/strict';
import { readFileSync as read } from 'node:fs';
import { checkedSeed, sources } from './compiler/bootstrap.mjs';
import { createAxiom } from './compiler/wasm-host.mjs';

const seed = await createAxiom(checkedSeed());
const first = seed.compile(sources(), 'statements.ax');
const bytes = read('target/axiom-readers/axiomc.wasm');
assert(!bytes.equals(first));
const second = await createAxiom(first);
assert(bytes.equals(second.compile(sources(), 'statements.ax')));
const rebuilt = await createAxiom(bytes);
assert(bytes.equals(rebuilt.compile(sources(), 'statements.ax')));
const source = 'main: Integer -> Integer ! {} = { n => n }\n';
const check = rebuilt.command(['check'], new Map(), source);
assert.equal(check.status, 0);
assert.equal(Buffer.from(check.output).toString(), 'Checked by rebuilt Axiom.\n');
JS

# Even a valid old cache cannot mask a replaced seed. Keep the last
# successful result and adapter when the compiler cannot start.
cp "$cache" rebuilt.wasm
cp out/src/readers.js saved
printf X >> compiler/seed.wasm
expect_failure node scripts/build-readers.mjs
grep -Fq 'seed digest mismatch' stderr
expect_failure compiler/build.sh --wasm-seed result
grep -Fq 'seed digest mismatch' stderr
cmp result/seed.wasm reference.wasm
cmp out/src/readers.js saved
cmp "$cache" rebuilt.wasm
mv compiler/seed.wasm damaged.wasm
expect_failure node scripts/build-readers.mjs
expect_failure compiler/build-project.sh graph
printf 'main: Integer -> Integer ! {} = { n => n }\n' | graph/axiomc check | grep -Fq 'Native contracts and bodies checked.'
AXIOMC_SEED="$d/reference.wasm" node scripts/build-readers.mjs
cmp out/src/readers.js saved
cmp "$cache" rebuilt.wasm
test ! -e used
echo "Axiom seed, source changes, cache recovery and failure isolation passed."
