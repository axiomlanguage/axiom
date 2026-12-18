#!/usr/bin/env bash
# Exercise the store selected by the entry's resolved effect mask.
# Same compiler, target, disk scratch, CC and AXIOM_RUNNER as test-grid.sh.
set -euo pipefail
if [[ $# != 3 || ! -d $3 ]]; then
    echo "usage: $0 compiler target-digit scratch-directory" >&2
    exit 2
fi
compiler=$1
target=$2
case "$target" in
    1) platform=x86_64-linux; flags=() ;;
    2) platform=aarch64-linux; flags=() ;;
    3) platform=x86_64-macos; flags=(-arch x86_64) ;;
    4) platform=arm64-macos; flags=(-arch arm64) ;;
    *) exit 2 ;;
esac
dir=$(mktemp -d "$3/axiom-wide.XXXXXXXX")
dir=$(cd "$dir" && pwd)
export TMPDIR="$dir"
echo "Axiom storage profiles for $platform in $dir"
checks=0
mkdir "$dir/root"
printf 'PQR' > "$dir/root/p"

build_store() {
    local name=$1 words=$2 bytes=$((8 * $2))
    shift 2
    "$compiler" check "$@" > "$dir/$name.check" || {
        head -3 "$dir/$name.check" >&2
        exit 1
    }
    "$compiler" compile --target "$platform" "$@" > "$dir/$name.s" || {
        head -3 "$dir/$name.s" >&2
        exit 1
    }
    if [[ "$words" == 0 ]]; then
        if grep -Fq AxCells "$dir/$name.s"; then echo "Unexpected cell array in $name" >&2; exit 1; fi
    elif [[ $target == 3 || $target == 4 ]]; then
        grep -Fxq ".zerofill __DATA,__bss,AxCells,$bytes,3" "$dir/$name.s"
    else
        awk '/^AxCells:$/ {getline; print}' "$dir/$name.s" | grep -Fxq "    .zero $bytes"
    fi
    "${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/$name.s" -o "$dir/$name"
}

assert_guards() {
    local listing=$dir/$1.s words=$2 pages=$(($2 / 4096))
    if [[ $target == 2 || $target == 4 ]]; then
        grep -Fxq "    cmp x0, #$pages, lsl #12" "$listing"
        grep -Fxq "    cmp x1, #$pages, lsl #12" "$listing"
        grep -Fxq "    cmp x3, #$pages, lsl #12" "$listing"
    else
        grep -Fxq "    cmpq \$$words, %rax" "$listing"
        grep -Fxq "    cmpq \$$words, %rsi" "$listing"
        grep -Fxq "    cmpq \$$words, %r8" "$listing"
    fi
}

expect_store() {
    local name=$1 input=$2 code=$3 text=$4 status=0
    printf '%s' "$input" > "$dir/$name.in"
    printf '%s' "$text" > "$dir/$name.expected"
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/$name" "$dir/root" < "$dir/$name.in" > "$dir/$name.out" || status=$?
    if [[ $status != "$code" ]] || ! cmp "$dir/$name.expected" "$dir/$name.out"; then
        echo "$name input $input expected exit $code and exact output, got $status" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

# Entry points choose the bound once. A callee uses the same bound even
# though it only declares Storage. The two path guards cover both ends of
# the slice. Invalid paths return zero and preserve the active input.
profile() {
    local name=$1 words=$2 extra=$3
    cat > "$dir/$name.ax" <<AX
effect ExtendedStorage
size: Integer = $words
write: (Integer, Integer) -> Integer ! {Storage} = {
    (i, value) => {
        store(i, value)
        return load(i)
    }
}
main: Integer -> Integer ! {Terminal, Files, Process, Storage$extra} = {
    n => {
        let mode = get(0)
        if load(0) != 0 or load(size - 1) != 0 { return 1 }
        if write(0, 91) != 91 or write(size - 1, 112) != 112 { return 2 }
        if size > 1048576 {
            if write(1048576, 123) != 123 { return 3 }
            if load(0) != 91 or load(size - 1) != 112 { return 4 }
        }
        if mode == 65 { return load(size) }
        if mode == 66 { return store(size, 7) }
        if mode == 67 { return load(-1) }
        if mode == 68 { return store(-1, 7) }
        if mode == 69 { return load(9223372036854775807) }
        if mode == 70 { let tooLarge = grid(1048577, 1, n); return 5 }
        if workspaceInput(1, size - 1, 1) != 1 { return 6 }
        put(get(0))
        if workspaceInput(1, size, 1) != 0 { return 7 }
        put(get(0))
        if workspaceInput(1, size - 1, 2) != 0 { return 8 }
        if workspaceInput(1, -1, 1) != 0 { return 9 }
        put(get(0))
        if get(0) != -1 { return 10 }
        return 0
    }
}
AX
    build_store "$name" "$words" "$dir/$name.ax"
    assert_guards "$name" "$words"
    expect_store "$name" X 0 PQR
    for mode in A B C D E F; do expect_store "$name" "$mode" 70 ''; done
}

profile ordinary 1048576 ''
profile extended 2097152 ', ExtendedStorage'

# Neither source spelling nor a marker on some other function is enough.
cat > "$dir/unselected.ax" <<'AX'
effect ExtendedStorage
other: Integer -> Integer ! {ExtendedStorage, Storage} = { n => load(n) }
main: Integer -> Integer ! {Storage} = {
    n => {
        let text = "effect ExtendedStorage"
        return load(1048576)
    }
}
AX
build_store unselected 1048576 "$dir/unselected.ax"
expect_store unselected '' 70 ''

cat > "$dir/marker.ax" <<'AX'
effect ExtendedStorage
main: Integer -> Integer ! {ExtendedStorage} = { n => n }
AX
build_store marker 0 "$dir/marker.ax"
expect_store marker '' 0 ''
sed 's/n => n/n => load(n)/' "$dir/marker.ax" > "$dir/denied.ax"
status=0
"$compiler" compile --target "$platform" "$dir/denied.ax" > "$dir/error" || status=$?
[[ $status == 1 && $(wc -l < "$dir/error") -eq 1 ]]
grep -Fq 'Undeclared or repeated effect' "$dir/error"
checks=$((checks + 1))

# The capability is a limit. Only instructions reserve the array.
cat > "$dir/pure.ax" <<'AX'
effect ExtendedStorage
main: Integer -> Integer ! {Storage, ExtendedStorage} = { n => n + 3 }
AX
build_store pure 0 "$dir/pure.ax"
expect_store pure '' 3 ''
cat > "$dir/indirect.ax" <<'AX'
effect ExtendedStorage
unused: Integer -> Integer ! {Storage} = { i => load(i) }
main: Integer -> Integer ! {} = { n => n }
AX
build_store indirect 1048576 "$dir/indirect.ax"
expect_store indirect '' 0 ''
cat > "$dir/path.ax" <<'AX'
main: Integer -> Integer ! {Terminal, Process, Files, Storage} = {
    n => workspaceInput(1, 0, 0)
}
AX
build_store path 1048576 "$dir/path.ax"
expect_store path '' 0 ''

# The selected declaration, not the local spelling, owns the effect.
cat > "$dir/effects.ax" <<'AX'
effect Ordinary
effect ExtendedStorage
AX
cat > "$dir/right.ax" <<'AX'
import { ExtendedStorage as Room } from "./effects.ax"
main: Integer -> Integer ! {Room, Storage} = {
    x => { store(2097151, 42); return load(2097151) }
}
AX
build_store imported 2097152 --project "$dir" right.ax
expect_store imported '' 42 ''
cat > "$dir/wrong.ax" <<'AX'
import { Ordinary as ExtendedStorage } from "./effects.ax"
main: Integer -> Integer ! {ExtendedStorage, Storage} = { x => load(1048576) }
AX
build_store renamed 1048576 --project "$dir" wrong.ax
expect_store renamed '' 70 ''
cat > "$dir/group.ax" <<'AX'
import { ExtendedStorage } from "./effects.ax"
main: Integer -> Integer ! {ExtendedStorage, Storage} = {
    x => { store(2097151, 23); return load(2097151) }
}
AX
build_store grouped 2097152 --units "$dir/effects.ax" "$dir/group.ax"
expect_store grouped '' 23 ''
echo "$checks storage profile checks passed on $platform"
