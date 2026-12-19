#!/usr/bin/env bash
# Check the shared structural byte and token layout at its actual limits.
set -euo pipefail
if [[ $# != 2 || ! -d $2 ]]; then
    echo "usage: $0 compiler scratch-directory" >&2
    exit 2
fi
compiler=$1
d=$(mktemp -d "$2/axiom-structural-room.XXXXXXXX")
export TMPDIR="$d"
n=0
limit=1939996

expect_room() {
    local want=$1 status=0
    shift
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$compiler" "$@" > "$d/out" || status=$?
    if [[ $status != "$want" ]]; then
        head -c 300 "$d/out" >&2
        echo "Expected status $want, got $status for $*" >&2
        exit 1
    fi
    n=$((n+1))
}

# A token at almost every byte, with a jump from the first line to its
# last brace. The final declaration starts far above the old token table.
awk -v limit="$limit" 'BEGIN {
    prefix = "Bits = {"
    suffix = "1}\nlast: Bits = 1\n"
    room = limit - length(prefix) - length(suffix)
    printf "%s", prefix
    for (i = 1; i < room; i += 2) printf "0,"
    if (room % 2) printf " "
    printf "%s", suffix
}' > "$d/dense.ax"
[[ $(wc -c < "$d/dense.ax") -eq $limit ]]
expect_room 0 values "$d/dense.ax"
grep -Fxq 'scalar assignments only: checked 1, open 0, invalid 0' "$d/out"
expect_room 0 outline "$d/dense.ax"
grep -Fxq "$((limit - 15)) 0 typed last" "$d/out"
expect_room 0 fmt "$d/dense.ax"
cmp "$d/dense.ax" "$d/out"
printf 'x' >> "$d/dense.ax"
for mode in values outline fmt; do
    expect_room 1 "$mode" "$d/dense.ax"
    grep -Fxq "outline at byte $limit: source exceeds $limit bytes" "$d/out"
done

# A maximum-sized draft stays opaque. A maximum-sized Unicode source
# checks the last multi-byte sequence without reading the path buffers.
printf '@draft\n%*s]' "$((limit-8))" '' > "$d/draft.ax"
expect_room 0 fmt "$d/draft.ax"
cmp "$d/draft.ax" "$d/out"
printf '%*s\360\237\214\212' "$((limit-4))" '' > "$d/unicode.ax"
expect_room 0 outline "$d/unicode.ax"
printf '%*s\360\237\214' "$((limit-3))" '' > "$d/unicode.ax"
expect_room 1 outline "$d/unicode.ax"
grep -Fxq "outline at byte $limit: invalid UTF-8" "$d/out"

# Module input charges the root, three separators, the exact key in
# quotes, three more separators, and the dependency. Test the last
# checked byte of a real dependency and the last possible module key.
printf 'import { Mode } from "k"\nmode: Mode = "ready"\n' > "$d/entry.ax"
root_size=$(wc -c < "$d/entry.ax")
decl='Mode = {ready, waiting}'
printf '%*s%s' "$((limit-root_size-9-${#decl}))" '' "$decl" > "$d/types.ax"
expect_room 0 values "$d/entry.ax" k "$d/types.ax"
grep -Fxq 'scalar assignments only: checked 1, open 0, invalid 0' "$d/out"
printf ' ' >> "$d/types.ax"
expect_room 1 values "$d/entry.ax" k "$d/types.ax"
grep -Fq "source exceeds $limit bytes" "$d/out"
printf '%*s' "$((limit-9))" '' > "$d/big.ax"
: > "$d/empty.ax"
expect_room 0 values "$d/big.ax" k "$d/empty.ax"
printf ' ' >> "$d/big.ax"
expect_room 1 values "$d/big.ax" k "$d/empty.ax"
grep -Fq "source exceeds $limit bytes" "$d/out"

# A workspace also counts the root configuration. The final matching
# brace is at the last available cell and names resolve across the gap.
mkdir "$d/root"
printf 'Axiom { names { set = PascalCase } }\n' > "$d/root/axiom.ax"
printf 'import { Mode } from "./types.ax"\nmode: Mode = "ready"\n' > "$d/root/main.ax"
prefix=$(wc -c < "$d/root/axiom.ax")
entry=$(wc -c < "$d/root/main.ax")
printf '%*s%s' "$((limit-prefix-entry-6-${#decl}))" '' "$decl" > "$d/root/types.ax"
expect_room 0 workspace "$d/root" main.ax
grep -Fxq 'workspace: indexed 2, opaque 0, missing 0, bindings 1' "$d/out"
grep -Fxq 'scalar values checked 1, open findings 0, invalid values 0' "$d/out"
grep -Fxq 'settings errors 0' "$d/out"
printf ' ' >> "$d/root/types.ax"
expect_room 1 workspace "$d/root" main.ax
grep -Fxq 'workspace limit exceeded, check incomplete' "$d/out"

# The lines reader reserves an 11-word root and an 11-word statement.
# The three separators and the emitted final newline fill the remaining
# space. One more input byte would collide with the lowest row.
printf '/*%*s*/' "$(((limit-26)/2-4))" '' > "$d/stream"
{ cat "$d/stream"; printf '\n'; } > "$d/braces"
expect_room 0 view "$d/stream" --from lines
cmp "$d/braces" "$d/out"
printf '/*%*s*/' "$(((limit-26)/2-3))" '' > "$d/stream"
expect_room 1 view "$d/stream" --from lines
grep -Fq 'source space' "$d/out"

# A braces input can use the entire structural region. Passing one byte
# more must stop in the structural reader, before executable packing.
main='main: Integer -> Integer ! {} = { x => 17 }'
printf '%*s%s' "$((limit-${#main}))" '' "$main" > "$d/program"
expect_room 0 check --from braces "$d/program"
grep -Fxq 'Native contracts and bodies checked.' "$d/out"
printf ' ' >> "$d/program"
expect_room 1 check --from braces "$d/program"
grep -Fxq "outline at byte $limit: source exceeds $limit bytes" "$d/out"
# Counted instruction stream. Entry and exit, initialization, a self
# assignment and return use eight triples. Each increment adds four.
# A conditional allocates two labels even with an empty body.
awk 'BEGIN {
    print "main: Integer -> Integer ! {} = { n => { var x = 0"
    for (i = 0; i < 95998; i++) print "x=x+1"
    print "x=x\nreturn x } }"
}' > "$d/instructions.ax"
awk 'BEGIN {
    print "main: Integer -> Integer ! {} = { n => {"
    for (i = 0; i < 31162; i++) print "if true {}"
    print "return n } }"
}' > "$d/labels.ax"
for file in instructions labels; do
    expect_room 0 check "$d/$file.ax"
    grep -Fxq 'Native contracts and bodies checked.' "$d/out"
    if [[ $file == instructions ]]; then extra='x=x'; else extra='if true {}'; fi
    awk -v extra="$extra" 'NR == 2 {print extra} {print}' "$d/$file.ax" > "$d/extra.ax"
    expect_room 1 compile "$d/extra.ax"
    [[ $(wc -l < "$d/out") -eq 1 ]]
    grep -Fq 'limit exceeded' "$d/out"
done
echo "$n structural capacity checks passed"
