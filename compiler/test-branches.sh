#!/usr/bin/env bash
# Audit freshly emitted Linux compilers. Never execute a modified image.
set -euo pipefail
if [[ $# != 2 || ! -d $2 ]]; then
    echo "usage: $0 native-axiomc scratch-directory" >&2
    exit 2
fi
compiler=$1
here=$(cd "$(dirname "$0")" && pwd)
dir=$(mktemp -d "$2/axiom-branches.XXXXXXXX")
dir=$(cd "$dir" && pwd)
export TMPDIR="$dir"
check() {
    (cd "$here/../proofs" && lake env lean -DwarningAsError=true --run CheckBranches.lean "$@")
}
reject() {
    local pos=$1 expected=$2 byte
    cp "$dir/$cpu" "$dir/changed"
    byte=$(od -An -tu1 -j "$pos" -N1 "$dir/changed")
    printf '%b' "$(printf '\\%03o' "$((byte ^ 1))")" |
        dd of="$dir/changed" bs=1 seek="$pos" conv=notrunc 2>/dev/null
    if check check "$cpu" "$dir/flow" "$dir/changed" "$dir/layout" > "$dir/log" 2>&1; then
        echo "Accepted altered $cpu instruction at $pos" >&2
        exit 1
    fi
    grep -F "$expected" "$dir/log" || { cat "$dir/log"; exit 1; }
}

"$compiler" compile --target "$(uname -m)-linux-elf" --project "$here" elf/offsets.ax > "$dir/offsets"
chmod +x "$dir/offsets"
run() {
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/offsets"
}
for cpu in x86_64 aarch64; do
    "$compiler" flow --target "$cpu-linux" --project "$here" statements.ax > "$dir/flow"
    "$compiler" compile --target "$cpu-linux-elf" --project "$here" statements.ax > "$dir/$cpu"
    "$compiler" signatures --target "$cpu-linux" --project "$here" statements.ax > "$dir/sig"
    check plan "$cpu" "$dir/flow" "$dir/sig" | run > "$dir/layout"
    check check "$cpu" "$dir/flow" "$dir/$cpu" "$dir/layout"

    # The first conditional uses a fixed prefix followed by a signed field.
    base=$(nm -n "$dir/$cpu" | awk '/ t AxFn[0-9]+$/ && !seen++ {print $1}')
    row=$(awk '$1 == 3 {print NR - 1; exit}' "$dir/flow")
    offset=$(sed -n "${row}p" "$dir/layout")
    site=$((16#$base + offset))
    if [[ $cpu == x86_64 ]]; then
        reject "$((site + 12))" "wrong opcode at $site"
        reject "$((site + 13))" "wrong destination at $site"
    else
        reject "$((site + 4))" "wrong opcode at $site"
        reject "$((site + 8))" "wrong destination at $site"
    fi
done
