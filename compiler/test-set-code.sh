#!/usr/bin/env bash
# An invalid declaration is a diagnostic. A well-typed program receiving
# a value outside the allowed set stops at the contract boundary.
set -euo pipefail
compiler=$1
target=$2
dir=$(mktemp -d "$3/axiom-set-code.XXXXXXXX")
export TMPDIR="$dir"
here=$(cd "$(dirname "$0")" && pwd)
case "$target" in
    1|2) flags=() ;;
    3) flags=(-arch x86_64) ;;
    4) flags=(-arch arm64) ;;
    *) exit 2 ;;
esac
checks=0
compile() {
    { printf '%s' "$target"; cat "$1"; } | "$compiler" > "$dir/test.s" || {
        head -2 "$dir/test.s" >&2
        exit 1
    }
    "${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/test.s" -o "$dir/program"
}
run() {
    local code=0
    printf '%s' "$1" | ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/program" > "$dir/actual" || code=$?
    if [[ $code != "$2" ]]; then
        echo "input $1 returned $code, expected $2" >&2
        exit 1
    fi
    printf '%b' "$3" | cmp "$dir/actual" -
    checks=$((checks+1))
}
reject() {
    local status=0
    printf '%s\n%s\n' "$1" 'main: Integer -> Integer ! {} = { n => n }' |
        "$compiler" check > "$dir/diagnostic" || status=$?
    if [[ $status != 1 ]] || ! grep -q '^axiomc [0-9]' "$dir/diagnostic"; then
        echo "expected source rejection, got $status on $1" >&2
        head -c 160 "$dir/diagnostic" >&2
        exit 1
    fi
    checks=$((checks+1))
}

compile "$here/set-example.ax"
run '' 0 '30 330\n'

cat > "$dir/sets.ax" <<'AX'
import { Terminal } from "axiom:effects"

Size = 0..10
Shifted = Size + 10
Pair = {1, 2} * 3
Both = (0..9 | 20..29) + 1
Odd = Natural * 2 + 1
Half = 0..10 by 2 * 0.5
Down = 0..5 by 2 * -1
Point = -0.25..18.5 by 0.75
Empty = {} * 0
Mixed = {3, 5} | 6..10 & 0..8 \ {7}
Aligned = -100..100 by 2.5
Offset = (2..6 by 2 + 3) * -2
Low = ..2 by 2
High = 3.. by 2
Every = Integer by 3
Nothing = (0..3 & 5..8)
Closed = 0..10 by 1e-1
Fine = 0.000000000000000001..8 by 0.000000000000000003
Cadence = 1..100 by 4 & 3..100 by 6
Occupied = (1..100 by 4 & 3..100 by 6) * 0
Excluded = (0..100 by 4 & 3..100 by 6) * 0
Clipped = (1..8 by 4 & 3..8 by 6) * 0
Record { slot: Pair = 6 }
slot: Shifted = 11
inlineSlot: Shifted & 12..15 = 13
selection: Mixed = 5
boundedSlot: Natural * 2 + 1 -> 1..9 ! {} = {
    n in Natural * 2 + 1 => n
}
readSlot: {3, 6} -> Integer ! {} = {
    value in {3, 6} => value
}

main: Integer -> Integer ! {Terminal} = {
    unused => {
        let mode = get(0)
        let n = get(0) - 48
        if mode == 65 { let a: Shifted = n; return a }
        if mode == 66 { let b: Pair = n; return b }
        if mode == 67 { let c: Both = n; return c }
        if mode == 68 { let d: Odd = n; return d }
        if mode == 69 { let e: Half = n; return e }
        if mode == 70 { let f: Down = n; return -f }
        if mode == 71 { let g: Point = n; return g }
        if mode == 72 { let h: Empty = n; return h }
        if mode == 73 { let i: Mixed = n; return i }
        if mode == 74 { let j: Aligned = n; return j }
        if mode == 75 { let k: Offset = -n; return -k }
        if mode == 76 { let l: Low = n; return -l }
        if mode == 77 { let m: High = n; return m }
        if mode == 78 { let o: Every = n; return -o }
        if mode == 79 { let p: Nothing = n; return p }
        if mode == 80 { let q: Closed = n; return q }
        if mode == 81 { let r: Fine = n; return r }
        if mode == 82 { return readSlot(n) }
        if mode == 83 { return boundedSlot(n) }
        if mode == 84 { let u: (Shifted & 12..15) = n; return u }
        if mode == 85 { let cadence: Cadence = n; return cadence }
        if mode == 86 { let occupied: Occupied = n; return occupied }
        if mode == 87 { let excluded: Excluded = n; return excluded }
        if mode == 88 { let clipped: Clipped = n; return clipped }
        let slots: List(Pair) = [3, 6, Record {}.slot]
        return slots(1) + slot + selection
    }
}
AX
compile "$dir/sets.ax"
run 'A?' 15 ''
run 'A9' 70 ''
run 'B6' 6 ''
run 'B2' 70 ''
run 'CI' 25 ''
run 'C?' 70 ''
run 'D7' 7 ''
run 'D8' 70 ''
run 'D/' 70 ''
run 'E3' 3 ''
run 'E6' 70 ''
run 'F,' 4 ''
run 'F+' 70 ''
run 'F-' 70 ''
run 'F0' 0 ''
run 'G2' 2 ''
run 'G3' 70 ''
run 'H0' 70 ''
run 'I3' 3 ''
run 'I7' 70 ''
run 'I8' 8 ''
run 'I9' 70 ''
run 'J5' 5 ''
run 'J3' 70 ''
run 'K>' 14 ''
run 'K@' 70 ''
run 'L.' 2 ''
run 'L3' 70 ''
run 'M9' 9 ''
run 'M8' 70 ''
run 'N-' 3 ''
run 'N.' 70 ''
run 'O3' 70 ''
run 'P7' 7 ''
run 'Q1' 1 ''
run 'Q3' 70 ''
run 'R3' 3 ''
run 'R4' 70 ''
run 'S3' 3 ''
run 'S4' 70 ''
run 'S;' 70 ''
run 'T=' 13 ''
run 'T;' 70 ''
run 'U9' 9 ''
run 'UE' 21 ''
run 'U3' 70 ''
run 'V0' 0 ''
run 'V1' 70 ''
run 'W0' 70 ''
run 'X0' 70 ''
run '' 22 ''

# Check extreme signed residues without subtracting the original endpoints.
cat > "$dir/edge.ax" <<'AX'
Edge = -9223372036854775808..9223372036854775807 by 9223372036854775807
first: Edge = -9223372036854775808
last: Edge = 9223372036854775806
Big = {9000000000000000000} * 0.5
big: Big = 4500000000000000000
Tiny = 0.000000000000000001..0.000000000000000009 * 1e18
tiny: Tiny = 2.00
exact: Edge -> Integer ! {} = { n => n }
main: Integer -> Integer ! {Terminal} = {
    x => {
        if get(0) == 63 { return exact(0) }
        if big != 4500000000000000000 or tiny != 2 { return 3 }
        if exact(first) != first or exact(last) != last { return 2 }
        return 1 + exact(-1)
    }
}
AX
compile "$dir/edge.ax"
run '' 0 ''
run '?' 70 ''

reject 'A = {1, 2} * 3
bad: A = 5'
reject 'A = (0..9 | 20..29) + 1
bad: A = 12'
reject 'A = 0..10 by 2 * 0.5
bad: A = 6'
reject 'A = 0..5 by 2 * -1
bad: A = -5'
reject 'A = 0..10 \ {3}
Box { item: A = 3 }'
reject 'A = 1..9 by 0'
reject 'A = 1..9 by 0.2 by 1'
reject 'A = Integer + 0.5'
reject 'A = Integer by 2 + 1'
reject 'A = {1, false}'
reject 'A = {1} * 9223372036854775807 + 1'
reject 'A = {-9223372036854775808} * -1'
reject 'A = 0..9223372036854775807 * 2'
reject 'A = {1} + 1e-19'
reject 'A = 1..2 by 1e40'
reject 'A = {1.5}
bad: A = 1'
reject 'A = {1, 3} & {2}
bad: A = 2'
reject 'A = (1..2 | 4..5) / 2'
reject 'A = 0..9
bad: A = "abc"'
reject 'A = {1} * 0
bad: A = 1'
echo "$checks numeric set compiler checks passed for target $target"
