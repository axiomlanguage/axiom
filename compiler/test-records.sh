#!/usr/bin/env bash
# Same arguments and optional CC / AXIOM_RUNNER as compiler/test.sh.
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
dir=$(mktemp -d "$3/axiom-records.XXXXXXXX")
export TMPDIR="$dir"
echo "Axiom records target $target, test files in $dir"
checks=0

compile_record() {
    { printf '%s' "$target"; cat; } > "$dir/$1.input"
    "$compiler" < "$dir/$1.input" > "$dir/$1.s" || {
        head -n 2 "$dir/$1.s" >&2
        exit 1
    }
    "${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/$1.s" -o "$dir/$1"
}

expect_record() {
    local actual=0
    printf '%s' "$2" > "$dir/$1.in"
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/$1" < "$dir/$1.in" > "$dir/$1.out" || actual=$?
    if [[ $actual != "$3" || -s "$dir/$1.out" ]]; then
        echo "$1 on input $2 expected status $3 and no output, received $actual" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

# In each rejection, verify a single compiler diagnostic before assembly.
reject_record() {
    local actual=0
    printf '%s%s\nmain: Integer -> Integer ! {} = { arg => { %s } }\n' \
        "$target" "$2" "$3" > "$dir/$1.input"
    "$compiler" < "$dir/$1.input" > "$dir/$1.out" || actual=$?
    if [[ $actual != 1 || $(wc -l < "$dir/$1.out") -ne 1 ]] ||
       ! grep -Eq '^axiomc at byte -?[0-9]+, token [0-9]+, error [0-9]+$' "$dir/$1.out"; then
        echo "$1 should have failed with one diagnostic" >&2
        head -n 2 "$dir/$1.out" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

# Evaluate initializers in source order, then select by declaration layout.
# Reuse whole subrecords in other constructors without exposing a pointer.
compile_record scene <<'AX'
Point { x: Integer, y: Natural }
Path {
    start: Point
    end: Point
}
Tone = {green, red}
Pixel { tone: Tone, active: Bool, where: Point }
main: Integer -> Integer ! {Terminal} = {
    arg => {
        let p = Point { y = get(0) - 48, x = get(0) - 48 }
        let q: Point = Point(x: p.y + 1, y: p.x + 1)
        let segment = Path { end = q, start = Point { x = 11, y = 9 } }
        let sample = Pixel { active = true, tone = green, where = segment.end }
        if sample.tone != green or not sample.active { return 1 }
        if segment.start.y != 9 or get(0) != -1 { return 2 }
        return sample.where.x * 10 + sample.where.y
    }
}
AX
expect_record scene 42 53
expect_record scene 14 25

# A failed range or natural conversion must stop before the next effect.
compile_record guards <<'AX'
Odd = -3..3 by 2
Sample { odd: Odd, positive: Natural, mark: Integer }
main: Integer -> Integer ! {Terminal} = {
    arg => {
        let s = Sample { odd = get(0) - 48, positive = get(0) - 48, mark = put(65) }
        return s.positive
    }
}
AX
expect_record guards 23 70
expect_record guards 51 70
expect_record guards 1 70

# Thirty-one leaves fit next to the argument. A neighboring local no longer fits.
fields="f0: Integer"
values="f0 = 0"
for ((i=1; i<=30; i++)); do
    fields="$fields, f$i: Integer"
    values="$values, f$i = $i"
done
compile_record full <<AX
Many { $fields }
main: Integer -> Integer ! {} = { arg => {
    let m = Many { $values }
    return m.f30
} }
AX
expect_record full '' 30
reject_record overflow "Many { $fields }" "let m = Many { $values }; let other = 1; return 0"
reject_record nestedOverflow "Many { $fields } Pair { a: Many, b: Many }" 'return 0'

point='Point { x: Integer, y: Integer }'
p='let p = Point { x = 3, y = 4 }'
compile_record positional <<'AX'
Point { x: Integer, y: Integer = 4 }
Pair { a: Point, b: Point }
main: Integer -> Integer ! {Terminal} = {
    arg => {
        let p = Pair(Point(get(0) - 48), Point(y: 5, x: get(0) - 48))
        return p.a.x * 10 + p.b.x + p.a.y + p.b.y
    }
}
AX
expect_record positional '37' 46
reject_record excess "$point" 'let p = Point(1, 2, 3); return p.x'
reject_record short "$point" 'let p = Point(1); return p.x'
reject_record wrongPosition "$point" 'let p = Point(true, 2); return p.x'
reject_record mixedFirst "$point" 'let p = Point(x: 1, 2); return p.x'
reject_record mixedLast "$point" 'let p = Point(1, y: 2); return p.x'
reject_record duplicateField 'Point { x: Integer, x: Integer }' 'return 0'
reject_record recursive 'Point { next: Point }' 'return 0'
reject_record empty 'Point {}' 'return 0'
reject_record missing "$point" 'let p = Point { x = 1 }; return 0'
reject_record duplicate "$point" 'let p = Point { x = 1, x = 2, y = 3 }; return 0'
reject_record unknown "$point" 'let p = Point(x: 1, z: 2); return 0'
reject_record wrongFieldSet "$point" 'let p = Point(x: 1, y: true); return 0'
reject_record otherEnum 'A = {yes, no} B = {ok, wrong} Box { field: A }' 'let p = Box { field = ok }; return 0'
reject_record wrongShape "$point Other { x: Integer, y: Integer }" 'let p: Other = Point(x: 1, y: 2); return 0'
reject_record wrongCopy "$point Other { x: Integer, y: Integer } Box { field: Other }" "$p; let b = Box { field = p }; return 0"
# Replacement works on the whole value. Earlier copies and the immutable
# record given to the constructor must retain all their original leaves.
compile_record snapshots <<'AX'
Point { x: Integer, y: Integer }
Move { from: Point, next: Point }
main: Integer -> Integer ! {} = {
    n => {
        let start = Point(x: 3, y: 4)
        var p = Point(x: 5, y: 6)
        let before = p
        let pair = Move(from: start, next: p)
        p = Point(x: p.y, y: p.x)
        if before.x != 5 or before.y != 6 { return 1 }
        if pair.from.x != 3 or pair.next.x != 5 { return 2 }
        if p.x != 6 or p.y != 5 { return 3 }
        p = start
        return p.x * 10 + p.y
    }
}
AX
expect_record snapshots '' 34
reject_record mutableField "$point" 'var p = Point(x: 1, y: 2); p.x = 9; return p.x'
reject_record mutableWrong "$point Other { x: Integer, y: Integer }" 'var p = Point(x: 1, y: 2); p = Other(x: 3, y: 4); return p.x'
reject_record mutableIncomplete "$point" 'var p = Point(x: 1, y: 2); p = Point(x: 9); return p.x'
reject_record mutableSelf "$point" 'var p = Point(x: 1, y: p.x); return 0'
reject_record duplicateFrom 'Route { from: Integer, from: Text }' 'return 0'
reject_record reservedFrom "$point" 'let from = 3; return from'
reject_record assignField "$point" "$p; p.x = 9; return p.x"
reject_record uninitialized "$point" 'let p = Point { x = 1, y = p.x }; return 0'
reject_record badRead "$point" "$p; return p.z"
reject_record badPath "$point" "$p; return p.x.y"
reject_record escape "$point" "$p; return p"
reject_record nestedEscape "$point Box { field: Point }" "$p; let b = Box { field = p }; return b.field"
reject_record asList "$point" "$p; return count(p)"
reject_record asIndex "$point" "$p; return p(0)"
reject_record outside "$point" "if true { $p }; return p.x"
reject_record effect "$point" 'let p = Point { y = 1, x = get(0) }; return p.y'
printf '%s record checks passed for target %s\n' "$checks" "$target"
