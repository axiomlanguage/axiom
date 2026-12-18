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
dir=$(mktemp -d "$3/axiom-join.XXXXXXXX")
export TMPDIR="$dir"
echo "Axiom join target $target, test files in $dir"
checks=0

build_join() {
    cat > "$dir/$1.ax"
    "$compiler" compile --target "$platform" "$dir/$1.ax" > "$dir/$1.s" || {
        head -n 2 "$dir/$1.s" >&2
        exit 1
    }
    "${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/$1.s" -o "$dir/$1"
}

expect_join() {
    local name=$1 input=$2 status=$3 expected=$4 actual=0
    printf '%s' "$input" > "$dir/$name.in"
    printf '%b' "$expected" > "$dir/$name.expected"
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/$name" < "$dir/$name.in" > "$dir/$name.out" || actual=$?
    if [[ $actual != "$status" ]] || ! cmp "$dir/$name.expected" "$dir/$name.out"; then
        echo "$name expected status $status and exact output, received $actual" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

reject_join() {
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

# Left-to-right effects, repeated handles, both empty cases and appending
# a single element to a returned value. No old list may change.
build_join order <<'AX'
readPair: Integer -> List(Integer) ! {Terminal} = {
    n => [get(0) - 48, get(0) - 48]
}
merge: (List(Integer), List(Integer)) -> List(Integer) ! {} = {
    (a, b) => a + b
}
main: Integer -> Integer ! {Terminal, Storage} = {
    x => {
        store(0, 123)
        store(1048575, 456)
        let pair = readPair(x) + readPair(x)
        let empty: List(Integer) = []
        let nothing = empty + empty
        let repeated = merge(pair, pair)
        let a = empty + repeated + empty
        let b = a + [-7]
        if count(nothing) != 0 or count(a) != 8 or count(b) != 9 { return 1 }
        if count(pair) != 4 or pair(0) != 3 or pair(3) != 5 { return 2 }
        if b(8) != -7 or get(0) != -1 { return 3 }
        if load(0) != 123 or load(1048575) != 456 { return 4 }
        var packed = 0
        for v in a { packed = packed * 10 + v }
        decimal(packed)
        return 0
    }
}
AX
expect_join order 3145 0 31453145

# The title collection pattern from examples/gen.axiom.
build_join titles <<'AX'
main: Integer -> Integer ! {Terminal} = {
    x => {
        let words: List(Text) = ["first", "second", "third"]
        var found: List(Text) = []
        for word in words { found = found + [word] }
        for title in found { line(title) }
        return count(found)
    }
}
AX
expect_join titles '' 3 'first\nsecond\nthird\n'

items=0
for ((i=1; i<=29; i++)); do items="$items,$i"; done
build_join limits <<AX
main: Integer -> Integer ! {Terminal} = {
    x => {
        let thirty: List(Natural) = [$items]
        let one: List(Natural) = [30]
        let full = thirty + one
        let mode = get(0)
        if mode == 65 {
            let left = full + one
            if left(0) != 0 or left(31) != 30 { return 2 }
            return count(left)
        }
        if mode == 66 {
            let right = one + full
            if right(0) != 30 or right(1) != 0 { return 3 }
            return count(right)
        }
        if mode == 67 { let negative = one + [-1] }
        let ok = full + []
        if count(ok) != 31 or ok(30) != 30 or ok(0) != 0 { return 1 }
        return count(thirty)
    }
}
AX
expect_join limits X 30 ''
for mode in A B; do expect_join limits "$mode" 32 ''; done
expect_join limits C 70 ''

build_join payload < "$(dirname "$0")/elf/lists.ax"
expect_join payload X 0 ''
for mode in A B C D E; do expect_join payload "$mode" 70 ''; done

# Fill the last block. An additional append must fail even for two empty
# lists. If either source were reused the extra append would have succeeded.
build_join capacity <<'AX'
main: Integer -> Integer ! {Terminal} = {
    x => {
        let first: List(Integer) = [25]
        let empty: List(Integer) = []
        var current = first
        for i in 1..32766 { current = current + empty }
        if get(0) == 65 { current = empty + empty }
        return current(0) + first(0)
    }
}
AX
expect_join capacity X 50 ''
expect_join capacity A 70 ''

reject_join mismatch 'let a: List(Integer) = []; let b: List(Text) = []; let c = a + b; return count(c)'
reject_join scalar 'let xs: List(Integer) = [0]; let ys = xs + x; return count(ys)'
reject_join bool 'let xs: List(Integer) = [0]; let ys = xs + [true]; return count(ys)'
printf '%s join checks passed for target %s\n' "$checks" "$target"
