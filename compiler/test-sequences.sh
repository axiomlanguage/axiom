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
    1|2) flags=() ;;
    3) flags=(-arch x86_64) ;;
    4) flags=(-arch arm64) ;;
    *) echo "Expected 1, 2, 3 or 4" >&2; exit 2 ;;
esac
dir=$(mktemp -d "$3/axiom-sequences.XXXXXXXX")
export TMPDIR="$dir"
echo "Axiom sequence target $target, test files in $dir"
checks=0

compile_sequence() {
    { printf '%s' "$target"; cat; } > "$dir/$1.input"
    "$compiler" < "$dir/$1.input" > "$dir/$1.s" || {
        head -n 2 "$dir/$1.s" >&2
        exit 1
    }
    "${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/$1.s" -o "$dir/$1"
}

expect_sequence() {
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

reject_sequence() {
    local status=0
    printf '%s%s\nmain: Integer -> Integer ! {} = { x => { %s } }\n' \
        "$target" "${3:-}" "$2" > "$dir/$1.input"
    "$compiler" < "$dir/$1.input" > "$dir/$1.out" || status=$?
    if [[ $status != 1 || $(wc -l < "$dir/$1.out") -ne 1 ]] ||
       ! grep -Eq '^axiomc at byte -?[0-9]+, token [0-9]+, error [0-9]+$' "$dir/$1.out"; then
        echo "$1 should have failed with one diagnostic" >&2
        head -n 2 "$dir/$1.out" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

# docs/sketch/2-levels.axiom. Also transfer a frame-local list to a pure
# function. Its items must be checked against Natural before the call.
compile_sequence sum <<'AX'
sum: List(Natural) -> Natural ! {} = {
    values in List(Natural) => {
        var total = 0
        for value in values { total = total + value }
        return total
    }
}
main: Integer -> Integer ! {Terminal} = {
    x => {
        if sum([]) != 0 or sum([1, 2, 3]) != 6 { return 1 }
        let local = [1, get(0) - 48, 3]
        return sum(local)
    }
}
AX
expect_sequence sum 2 6 ''
expect_sequence sum 0 4 ''
expect_sequence sum / 70 ''

# Arguments arrive in source order. Returning or copying a list keeps its
# original value live when another variable is rebound, including in a loop.
compile_sequence order <<'AX'
readValues: Integer -> List(Integer) ! {Terminal} = {
    dummy => { return [get(0) - 48, get(0) - 48, get(0) - 48] }
}
identity: List(Integer) -> List(Integer) ! {} = {
    xs in List(Integer) => xs
}
main: Integer -> Integer ! {Terminal, Storage} = {
    x => {
        var current: List(Integer) = identity(readValues(x))
        let old = current
        store(0, 1)
        store(1048575, 2)
        var digits = 0
        for k in current {
            digits = digits * 10 + k
            current = [9]
        }
        if digits != 247 or old(0) != 2 or old(2) != 7 { return 1 }
        if count(current) != 1 or current(0) != 9 { return 2 }
        if load(0) != 1 or load(1048575) != 2 or get(0) != -1 { return 3 }
        let local = [-2, 1]
        current = local
        return 10 + current(0) + old(1)
    }
}
AX
expect_sequence order 247 12 ''

compile_sequence types <<'AX'
Names = List(Text)
Color = {blue, red}
Odd = -3..9 by 2
tones: Bool -> List(Color) ! {} = {
    true => [blue, red]
    false => [red]
}
names: Names -> List(Text) ! {} = { values => values }
main: Integer -> Integer ! {Terminal} = {
    x => {
        let values: List(Odd) = [-3, get(0) - 48, 9]
        let flags: List(Bool) = [true, false]
        let palette = tones(flags(0))
        if palette(0) != blue or palette(1) != red or flags(1) { return 1 }
        let words: Names = names(["é", "hello"])
        if count(words) != 2 or count(words(0)) != 2 { return 2 }
        for word in words { line(word) }
        return values(1) + 10
    }
}
AX
expect_sequence types 3 13 'é\nhello\n'
expect_sequence types 2 70 ''
expect_sequence types / 9 'é\nhello\n'

items=0
for ((i=1; i<=30; i++)); do items="$items,$i"; done
compile_sequence limits <<AX
main: Integer -> Integer ! {Terminal} = {
    x => {
        let full: List(Integer) = [$items]
        let empty: List(Natural) = []
        let mode = get(0)
        if mode == 65 { return full(-1) }
        if mode == 66 { return full(31) }
        if mode == 67 { return full(9223372036854775807) }
        if mode == 68 { return full(-9223372036854775807 - 1) }
        if mode == 69 { return empty(0) }
        if count(empty) != 0 or count(full) != 31 { return 1 }
        let count: List(Integer) = [14, 56]
        if count(1) != 56 { return 2 }
        return full(0) + full(30)
    }
}
AX
for mode in A B C D E; do
    expect_sequence limits "$mode" 70 ''
done
expect_sequence limits F 30 ''

# A full arena still permits reads of both endpoints. Rebinding a handle
# does not free the backing storage or allow a stale handle to alias it.
compile_sequence capacity <<'AX'
main: Integer -> Integer ! {Terminal} = {
    x => {
        var recent: List(Natural) = [13]
        let first = recent
        for i in 1..32767 { recent = [i] }
        if first(0) != 13 or recent(0) != 32767 or count(recent) != 1 { return 1 }
        if get(0) == 65 { recent = [] }
        return first(0)
    }
}
AX
expect_sequence capacity X 13 ''
expect_sequence capacity A 70 ''

compile_sequence infer <<'AX'
Point { x: Integer }
main: Integer -> Integer ! {} = {
    n => {
        let a = Point(x: 41)
        let pair = [a, Point(x: 1)]
        let rows = [pair, pair]
        let choices = [true, false]
        if choices(1) { return 1 }
        return rows(0)(0).x + rows(1)(1).x
    }
}
AX
expect_sequence infer '' 42 ''
reject_sequence inferMismatch 'let xs = [A(x: 1), B(x: 1)]; return 0' 'A { x: Integer } B { x: Integer }'
reject_sequence inferMixed 'let xs = ["a", false]; return 0'
# A carry across four full groups, a final partial group and reads
# on both sides of every boundary. Each get must execute exactly once.
calls='get(0)'
digits=0
for ((i=1; i<159; i++)); do calls="$calls,get(0)"; digits+=$((i % 10)); done
compile_sequence wide <<AX
main: Integer -> Integer ! {Terminal} = { x => {
    let ys: List(Integer) = [$calls]
    if count(ys) != 159 or get(0) != -1 { return 1 }
    for i in 0..158 { if ys(i) != 48 + i % 10 { return 2 } }
    let nested: List(List(Integer)) = [ys, ys + ys]
    return nested(1)(317)
} }
AX
expect_sequence wide "$digits" 56 ''
reject_sequence trailing "let ys: List(Integer) = [$items,31,]; return 0"
reject_sequence lateType "let ys: List(Integer) = [$items,31,true]; return 0"
reject_sequence wrongElement 'let ys: List(Integer) = [true]; return 0'
reject_sequence heterogeneous 'let ys: List(Text) = ["a",3]; return 0'
compile_sequence nested <<'AX'
Rows = List(List(Integer))
sum: Rows -> Integer ! {} = {
    rows => {
        var result = 0
        for row in rows {
            for value in row { result = result + value }
        }
        return result
    }
}
main: Integer -> Integer ! {Terminal} = {
    n => {
        let original: Rows = [[1, 2], [], [3]]
        let copy: List(List(Integer)) = original + [[4, 5]]
        let mode = get(0)
        if mode == 65 { return original(1)(0) }
        if mode == 66 { return copy(4)(0) }
        if mode == 67 { return copy(-1)(0) }
        var g = grid(1, 1, 42)
        let data: List(List(Grid(Integer))) = [[g]]
        g[0, 0] = 0
        var extracted = data(0)(0)
        extracted[0, 0] = 99
        if data(0)(0)[0, 0] != 42 or g[0, 0] != 0 { return 1 }
        if count(copy(3)) != 2 or count(original) != 3 { return 2 }
        return sum(copy) + original(0)(1)
    }
}
AX
expect_sequence nested X 17 ''
for mode in A B C; do expect_sequence nested "$mode" 70 ''; done
reject_sequence nested 'let ys: List(List(Integer)) = [1]; return 0'
reject_sequence nestedBool 'let ys: List(List(Integer)) = [[true]]; return 0'
reject_sequence nestedType 'let ys: List(List(Integer)) = []; let zs: List(List(Text)) = ys; return count(zs)'
reject_sequence nestedGrid 'let ys: List(List(Integer)) = []; return width(ys)'
reject_sequence nestedHandle 'let ys: List(List(Integer)) = [[1]]; return ys(0)'
reject_sequence unequal 'let a: List(Integer) = [1]; if a == a { return 1 }; return 0'
reject_sequence untyped 'return count([1, 2])'
reject_sequence assign 'let a: List(Integer) = [1]; a = [2]; return 0'
reject_sequence mutate 'var a: List(Integer) = [1]; a(0) = 2; return 0'
reject_sequence retype 'let a: List(Natural) = [2]; var b: List(Integer) = []; b = a; return 0'
reject_sequence call 'let a: List(Natural) = [2]; return f(a)' 'f: List(Integer) -> Integer ! {} = { a => count(a) }'
reject_sequence forge 'let a: List(Integer) = 0; return a(0)'
reject_sequence escape 'let a: List(Integer) = []; return a'
reject_sequence fakeIndex 'let a: List(Integer) = [1]; return a(false)'
reject_sequence mixedEnums 'let g: List(Gear) = [on]; return 0' 'Switch = {on, off} Gear = {low, high}'
reject_sequence purity 'let a: List(Integer) = [get(0)]; return 0'
reject_sequence self 'let a: List(Integer) = [a(0)]; return 0'
reject_sequence leak 'if true { let a: List(Integer) = [] }; return count(a)'
reject_sequence loopScope 'let a: List(Integer) = [4]; for n in a { pass }; return n'
printf '%s sequence checks passed for target %s\n' "$checks" "$target"
