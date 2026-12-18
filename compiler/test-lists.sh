#!/usr/bin/env bash
# Use the same compiler, target digit, scratch directory and cross-run settings as test.sh.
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
dir=$(mktemp -d "$3/axiom-lists.XXXXXXXX")
export TMPDIR="$dir"
echo "Axiom lists target $target, test files in $dir"
checks=0

compile_list() {
    { printf '%s' "$target"; cat; } > "$dir/$1.input"
    "$compiler" < "$dir/$1.input" > "$dir/$1.s" || {
        head -n 2 "$dir/$1.s" >&2
        exit 1
    }
    "${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/$1.s" -o "$dir/$1"
}

expect_result() {
    local actual=0
    printf '%s' "$2" > "$dir/$1.in"
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/$1" < "$dir/$1.in" > "$dir/$1.out" || actual=$?
    if [[ $actual != "$3" || -s "$dir/$1.out" ]]; then
        echo "$1 on input $2 expected status $3 and no output, received $actual" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

reject_list() {
    local actual=0
    printf '%smain: Integer -> Integer ! {} = { x => { %s } }\n' "$target" "$2" > "$dir/$1.input"
    "$compiler" < "$dir/$1.input" > "$dir/$1.out" || actual=$?
    if [[ $actual != 1 || $(wc -l < "$dir/$1.out") -ne 1 ]] ||
       ! grep -Eq '^axiomc at byte -?[0-9]+, token [0-9]+, error [0-9]+$' "$dir/$1.out"; then
        echo "$1 should have failed at compile time with a single diagnostic" >&2
        head -n 2 "$dir/$1.out" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

compile_list identity < "$(dirname "$0")/list-identity.ax"
expect_result identity '' 0

# Read each argument once, in order. Exercise nesting, repeated values,
# empty loops, reuse of names after scope exit and a computed subscript.
compile_list visit <<'AX'
main: Integer -> Integer ! {Terminal} = {
    x => {
        let xs = [get(0) - 48, get(0) - 48, get(0) - 48]
        let ys = [xs(1), xs(1), -1]
        let empty = []
        if count(xs) != 3 or count(empty) != 0 { return 1 }
        var digits = 0
        var product = 0
        for a in xs {
            digits = digits * 10 + a
            for b in ys {
                product = product + a * b
            }
        }
        for a in empty { return 2 }
        if digits != 274 or product != 169 { return 3 }
        let a = xs(get(0) - 48)
        if get(0) != -1 { return 4 }
        return a + xs(count(xs) - 1)
    }
}
AX
expect_result visit 2740 6
expect_result visit 2741 11
expect_result visit 2742 8
expect_result visit 2743 70
expect_result visit 274 70

# The neighboring slot and the empty binding are never reachable.
compile_list bounds <<'AX'
main: Integer -> Integer ! {Terminal} = {
    x => {
        let single = [42]
        let other = [17]
        let empty = []
        let mode = get(0)
        if mode == 65 { return single(-1) }
        if mode == 66 { return single(1) }
        if mode == 67 { return single(9223372036854775807) }
        if mode == 68 { return single(-9223372036854775807 - 1) }
        if mode == 69 { return empty(0) }
        return single(other(0) - 17)
    }
}
AX
for mode in A B C D E; do
    expect_result bounds "$mode" 70
done
expect_result bounds F 42

# A list that starts a numeric range still needs both subscripts.
# A list named count has its own indexing operation.
compile_list names <<'AX'
main: Integer -> Integer ! {} = {
    x => {
        let endpoints = [2, 4]
        let count = [17, 23]
        var total = 0
        for i in endpoints(0)..endpoints(1) { total = total + i }
        for k in count /* local name */ { total = total + k }
        return total + count(1)
    }
}
AX
expect_result names '' 72

# 31 elements plus one argument exactly fill the frame.
items=0
for ((i=1; i<=30; i++)); do items="$items,$i"; done
compile_list full <<AX
main: Integer -> Integer ! {} = { x => {
    let xs = [$items]
    return xs(count(xs) - 1) + count(xs)
} }
AX
expect_result full '' 61
compile_list spill <<AX
main: Integer -> Integer ! {} = { x => {
    let xs = [$items,31]
    return xs(31) + count(xs)
} }
AX
expect_result spill '' 63
reject_list mixedAfterSpill "let xs = [$items,31,false]; return 0"
reject_list noLoopRoom "let xs = [$items]; for a in xs { pass }; return 0"
compile_list rebound <<'AX'
main: Integer -> Integer ! {} = {
    x => {
        var xs = [1]
        let saved = xs
        xs = xs + [xs(0) + 2]
        xs = [xs(1), xs(0)]
        var words = ["first"]
        let before = words
        words = ["second"]
        if before(0) != "first" or words(0) != "second" { return 99 }
        return count(saved) * 10 + xs(0)
    }
}
AX
expect_result rebound '' 13
reject_list missingElement 'var xs = []; return 0'
reject_list badInferred 'var xs = [1, true]; return 0'
reject_list wrongReplacement 'var xs = [1]; xs = [true]; return 0'
reject_list frozen 'let xs = [1]; xs = [2]; return 0'
reject_list reassign 'let xs = [1]; xs = 3; return 0'
reject_list selfReference 'let xs = [1,xs(0)]; return 0'
reject_list mixed 'let xs = [1,true]; return 0'
reject_list boolIndex 'let xs = [1]; return xs(false)'
reject_list extraIndex 'let xs = [1]; return xs(0,1)'
reject_list badLength 'return count(x)'
reject_list unknown 'return count(missing)'
reject_list escape 'let xs = [1]; return xs'
reject_list asArgument 'let xs = [1]; return main(xs)'
reject_list mutableItem 'let xs = [1]; for a in xs { a = 2 }; return 0'
reject_list itemScope 'let xs = [1]; for a in xs { pass }; return a'
reject_list listScope 'if x == 0 { let xs = [1] }; return xs(0)'
reject_list nested 'let xs = [[1]]; return 0'
reject_list trailingComma 'let xs = [1,]; return 0'
printf '%s list checks passed for target %s\n' "$checks" "$target"
