#!/usr/bin/env bash
# Build a compiler whose own user-visible behaviour is different, use it
# on a new file and build the original compiler back from the original text.
set -euo pipefail
if [[ $# != 2 || ! -d $2 ]]; then
    echo "usage: $0 build-directory scratch-directory" >&2
    exit 2
fi
dir=$(mktemp -d "$2/axiom-rebuild.XXXXXXXX")
export TMPDIR="$dir"
compiler="$1/axiomc"
source="$1/compiler.ax"
sed 's/Native contracts and bodies checked\./Rebuilt compiler checked the source./' "$source" > "$dir/changed.ax"
"$compiler" compile "$dir/changed.ax" > "$dir/changed.s"
if cmp -s "$dir/changed.s" "$1/axiomc.s"; then
    echo "Changing a diagnostic did not change the generated compiler" >&2
    exit 1
fi
"${CC:-cc}" "$dir/changed.s" -o "$dir/changed"
printf '%s\n' 'main: Integer -> Integer ! {} = { n => n + 37 }' > "$dir/example.ax"
"$dir/changed" check "$dir/example.ax" | grep -Fxq 'Rebuilt compiler checked the source.'
"$dir/changed" compile "$dir/example.ax" > "$dir/example.s"
"${CC:-cc}" "$dir/example.s" -o "$dir/example"
actual=0
"$dir/example" || actual=$?
[[ $actual == 37 ]]
"$dir/changed" compile "$source" > "$dir/original.s"
cmp "$dir/original.s" "$1/axiomc.s"
echo "Changed compiler ran a new program and reproduced the original assembly."
