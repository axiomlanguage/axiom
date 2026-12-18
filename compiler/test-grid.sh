#!/usr/bin/env bash
# Same compiler, target, scratch directory, CC and AXIOM_RUNNER as test.sh.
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
    *) echo "Expected 1, 2, 3 or 4" >&2; exit 2 ;;
esac
dir=$(mktemp -d "$3/axiom-grid.XXXXXXXX")
export TMPDIR="$dir"
echo "Axiom grid target $target, test files in $dir"
checks=0

build_grid() {
    cat > "$dir/$1.ax"
    "$compiler" compile --target "$platform" "$dir/$1.ax" > "$dir/$1.s" || {
        head -n 2 "$dir/$1.s" >&2
        exit 1
    }
    "${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/$1.s" -o "$dir/$1"
}

expect_grid() {
    local name=$1 input=$2 status=$3 expected=$4 actual=0
    printf '%s' "$input" > "$dir/$name.in"
    printf '%b' "$expected" > "$dir/$name.expected"
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/$name" < "$dir/$name.in" > "$dir/$name.out" || actual=$?
    if [[ $actual != "$status" ]] || ! cmp "$dir/$name.expected" "$dir/$name.out"; then
        echo "$name input $input expected status $status and exact output, received $actual" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

reject_grid() {
    local actual=0
    printf '%smain: Integer -> Integer ! {} = { x => { %s } }\n' "$target" "$2" > "$dir/$1.input"
    "$compiler" < "$dir/$1.input" > "$dir/$1.out" || actual=$?
    if [[ $actual != 1 || $(wc -l < "$dir/$1.out") -ne 1 ]] ||
       ! grep -Eq '^axiomc at byte -?[0-9]+, token [0-9]+, error [0-9]+$' "$dir/$1.out"; then
        echo "$1 expected one diagnostic" >&2
        head -n 2 "$dir/$1.out" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

# Distinct positions in a non-square grid, both directions of mutation,
# immutable bindings, passing a grid to a function and returning one.
build_grid copy <<'AX'
edited: Grid(Integer) -> Grid(Integer) ! {} = {
    src => {
        var result = src
        result[2, 1] = 81
        return result
    }
}
main: Integer -> Integer ! {Storage} = {
    x => {
        store(0, 123)
        store(1048575, 456)
        var a = grid(3, 2, -7)
        a[0, 0] = 1
        a[1, 0] = 2
        a[0, 1] = 4
        a[2, 1] = 8
        let saved = a
        var b = a
        b[0, 1] = 16
        a[1, 0] = 32
        if width(a) != 3 or height(b) != 2 { return 1 }
        if a[0, 1] != 4 or b[1, 0] != 2 { return 2 }
        if saved[1, 0] != 2 or saved[0, 1] != 4 { return 3 }
        a = b
        b[0, 0] = 64
        if a[0, 0] != 1 or a[0, 1] != 16 { return 4 }
        let c = edited(b)
        if c[2, 1] != 81 or b[2, 1] != 8 or c[0, 0] != 64 { return 5 }
        if a[2, 0] != -7 or c[1, 1] != -7 { return 6 }
        if load(0) != 123 or load(1048575) != 456 { return 7 }
        return 0
    }
}
AX
expect_grid copy '' 0 ''

# Boolean and floating point elements keep their full machine words.
build_grid scalar <<'AX'
main: Integer -> Integer ! {} = {
    x => {
        var mask: Grid(Bool) = grid(3, 2, false)
        var values: Grid(Number) = grid(3, 2, -0.25)
        mask[2, 1] = true
        values[2, 1] = 1.75
        let oldMask = mask
        let oldValues = values
        mask[2, 1] = false
        values[2, 1] = 3
        if mask[2, 1] or oldMask[1, 1] { return 1 }
        if oldMask[2, 1] == false { return 2 }
        if values[2, 1] != 3.0 or oldValues[2, 1] != 1.75 { return 3 }
        if oldValues[0, 0] != -0.25 { return 4 }
        return 0
    }
}
AX
expect_grid scalar '' 0 ''

# Reject shapes before multiplying. Each axis is checked independently.
# A column spilling into the next row would still be inside the pool.
build_grid bounds <<'AX'
main: Integer -> Integer ! {Terminal} = {
    x => {
        let mode = get(0)
        if mode == 65 { let bad = grid(0, 1, 1) }
        if mode == 66 { let bad = grid(1, 0, 1) }
        if mode == 67 { let bad = grid(-1, 1, 1) }
        if mode == 68 { let bad = grid(1, -1, 1) }
        if mode == 69 { let bad = grid(1048577, 1, 1) }
        if mode == 70 { let bad = grid(1, 1048577, 1) }
        if mode == 71 { let bad = grid(1048576, 1048576, 1) }
        if mode == 72 { let bad = grid(4294967296, 4294967296, 1) }
        var a = grid(3, 2, 11)
        let b = grid(3, 2, 21)
        if mode == 73 { return a[3, 0] }
        if mode == 74 { return a[0, 2] }
        if mode == 75 { return b[-1, 1] }
        if mode == 76 { return b[2, -1] }
        if mode == 77 { a[3, 0] = 1 }
        if mode == 78 { a[0, 2] = 1 }
        if mode == 79 { a[-1, 1] = 1 }
        if mode == 80 { a[0, -1] = 1 }
        if mode == 81 { a[9223372036854775807, 1] = 1 }
        if mode == 82 { return b[0, -9223372036854775807 - 1] }
        return a[2, 1] + b[0, 0]
    }
}
AX
expect_grid bounds X 32 ''
for mode in A B C D E F G H I J K L M N O P Q R; do expect_grid bounds "$mode" 70 ''; done

# The grid assigned to an enclosing slot can survive an iteration.
# Reach the last descriptor, read it, then try one more allocation.
build_grid capacity <<'AX'
main: Integer -> Integer ! {Terminal} = {
    x => {
        let mode = get(0)
        if mode == 65 or mode == 66 {
            var tiny = grid(1, 1, 1)
            for i in 2..32767 { tiny = grid(1, 1, i) }
            if tiny[0, 0] != 32767 { return 1 }
            let last = grid(1, 1, 23)
            if mode == 65 { let extra = grid(1, 1, 0) }
            return last[0, 0]
        }
        var full = grid(1048576, 1, 19)
        full[1048575, 0] = 22
        if mode == 67 { let extra = grid(1, 1, 0) }
        if mode == 68 { let duplicate = full }
        if mode == 69 { return width(((full))) - 1048576 + height((full)) + ((full))[1048575, 0] }
        return width(full) - 1048576 + height(full) + full[1048575, 0]
    }
}
AX
for mode in X B E; do expect_grid capacity "$mode" 23 ''; done
for mode in A C D; do expect_grid capacity "$mode" 70 ''; done

reject_grid mixedAxes 'var a = grid(2, 2, 0); each i in 0..1 { a[i, 1] = i; a[0, i] = i }; return 0'
reject_grid immutable 'let a = grid(1, 1, 0); a[0, 0] = 1; return 0'
reject_grid scalarWrite 'var a = grid(1, 1, 0); a[0, 0] = true; return 0'
reject_grid scalarIndex 'var a = grid(1, 1, 0); return a[0, true]'
reject_grid fractional 'let a = grid(1, 1.25, 0); return width(a)'
reject_grid forged 'let a: Grid(Integer) = 1; return a[0, 0]'
reject_grid exposed 'let a = grid(1, 1, 0); return a'
reject_grid text 'let a = grid(1, 1, "abc"); return width(a)'
printf '%s grid checks passed for target %s\n' "$checks" "$target"
