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
dir=$(mktemp -d "$3/axiom-record-values.XXXXXXXX")
export TMPDIR="$dir"
echo "Record value target $target, test files in $dir"
checks=0

compile_value() {
    { printf '%s' "$target"; cat; } > "$dir/$1.input"
    "$compiler" < "$dir/$1.input" > "$dir/$1.s" || {
        head -n 2 "$dir/$1.s" >&2
        exit 1
    }
    "${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/$1.s" -o "$dir/$1"
}

expect_value() {
    local actual=0
    printf '%s' "$2" > "$dir/$1.in"
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/$1" < "$dir/$1.in" > "$dir/$1.out" || actual=$?
    if [[ $actual != "$3" || -s "$dir/$1.out" ]]; then
        echo "$1 expected status $3 and no output, received $actual" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

reject_value() {
    local status=0
    printf '%s%s\nmain: Integer -> Integer ! {} = { arg => { %s } }\n' \
        "$target" "$2" "$3" > "$dir/$1.input"
    "$compiler" < "$dir/$1.input" > "$dir/$1.out" || status=$?
    if [[ $status != 1 || $(wc -l < "$dir/$1.out") -ne 1 ]] ||
       ! grep -Eq '^axiomc at byte -?[0-9]+, token [0-9]+, error [0-9]+$' "$dir/$1.out"; then
        echo "$1 should have failed with one diagnostic" >&2
        head -n 2 "$dir/$1.out" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

# Subrecords from a local, a returned handle and a nested projection must
# have the same leaf layout. Distinct neighbors catch a wrong offset.
compile_value nested <<'AX'
Point { x: Integer, y: Natural = 5 }
Box { label: Text = "point", p: Point, active: Bool = true }
makePoint: Integer -> Point ! {} = { x => Point(x: x) }
makeBox: Point -> Box ! {} = { p => Box(p: p) }
getPoint: Box -> Point ! {} = { box => box.p }
main: Integer -> Integer ! {} = {
    arg => {
        let pt = makePoint(2)
        let box = Box(p: pt)
        let direct = Box(p: makePoint(9))
        let nested = makeBox(makePoint(7))
        let copy: Point = nested.p
        let rebound = Box(p: nested.p)
        let arr: List(Box) = [box, direct, nested, rebound]
        if box.p.x != 2 or direct.p.x != 9 { return 1 }
        if nested.p.y != 5 or copy.x != 7 or rebound.p.y != 5 { return 2 }
        if arr(0).label != "point" or not arr(1).active { return 3 }
        if getPoint(arr(1)).x != 9 { return 4 }
        let local = Point { y = 13, x = 12 }
        if makeBox(local).p.y != 13 { return 5 }
        return 0
    }
}
AX
expect_value nested '' 0

# A zero default, an absent field and a chosen zero have distinct meanings.
# Defaults occupy a full word even at the minimum and maximum integer.
compile_value defaults <<'AX'
State = {cold, warm}
Even = -10..10 by 2
standard: Even = -2
Info {
    state: State = cold
    score: Even = -> standard
    title: Text = "α"
    flag: Bool = false
    lower: Integer = -9223372036854775808
    upper: Integer = 9223372036854775807
    zero: Natural = 0
}
Group { entries: List(Info) }
make: Integer -> Info ! {} = { n => Info(score: n, flag: true, state: warm) }
main: Integer -> Integer ! {Terminal} = {
    x => {
        let original = Info()
        if original.score != -2 or original.state != cold or original.flag { return 1 }
        let group = Group { entries = [original, make(get(0) - 48), Info(zero: 4)] }
        if group.entries(1).state != warm or not group.entries(1).flag { return 2 }
        if group.entries(1).score != 0 or group.entries(1).title != "α" { return 3 }
        if group.entries(0).zero != 0 or group.entries(2).zero != 4 { return 4 }
        if group.entries(2).lower + group.entries(0).upper != -1 { return 5 }
        return 0
    }
}
AX
expect_value defaults 0 0
expect_value defaults 1 70

# Each record literal releases its temporary slots. A field order different
# from declaration order must not reorder external reads.
{
    cat <<'AX'
Pair { first: Integer, second: Integer }
join: Pair -> Integer ! {} = { p => p.first * 10 + p.second }
main: Integer -> Integer ! {Terminal} = {
    arg => {
        let digits = join(Pair(second: get(0) - 48, first: get(0) - 48))
        var sum = 0
AX
    for ((i=0; i<40; i++)); do
        echo '        sum = sum + join(Pair(first: 0, second: 1))'
    done
    echo '        return sum + digits'
    echo '    }'
    echo '}'
} | compile_value slots
expect_value slots 37 113

reject_value negative 'Bad { x: Natural = -1 }' 'return 0'
reject_value badStep 'Even = 0..10 by 2
Bad { x: Even = 3 }' 'return 0'
reject_value badBool 'Bad { x: Bool = 1 }' 'return 0'
reject_value badMember 'A = {a} B = {b} Bad { x: A = b }' 'return 0'
reject_value badText 'Bad { x: Text = 0 }' 'return 0'
reject_value badList 'Bad { x: List(Integer) = 0 }' 'return 0'
reject_value badNested 'Inner { n: Integer } Bad { x: Inner = 0 }' 'return 0'
reject_value badReference 'base: Integer = -1
Bad { x: Natural = -> base }' 'return 0'
reject_value noEffect 'Bad { x: Integer = get(0) }' 'return 0'
reject_value missing 'P { x: Integer = 3, y: Integer }' 'let p = P(); return p.x'
reject_value duplicate 'P { x: Integer = 3 }' 'let p = P(x: 1, x: 2); return p.x'
point='P { x: Integer }
f: P -> P ! {} = { p => p }'
reject_value forged "$point" 'return f(0).x'
reject_value leaked "$point" 'return f(P(x: 1))'
reject_value wrongShape "$point Q { x: Integer }" 'return f(Q(x: 1)).x'
reject_value badPath "$point" 'return f(P(x: 1)).y'
reject_value badListItem "$point" 'let ps: List(P) = [0]; return ps(0).x'
reject_value handleArithmetic "$point" 'return f(P(x: 1)) + 1'
reject_value handleEquality "$point" 'if f(P(x: 1)) == f(P(x: 1)) { return 1 }; return 0'
reject_value handleAsList "$point" 'return count(f(P(x: 1)))'
reject_value listAsRecord "$point" 'let xs: List(Integer) = [1]; return f(xs).x'
compile_value rebound <<'AX'
P { x: Natural }
f: P -> P ! {} = { p => p }
main: Integer -> Integer ! {} = {
    n => {
        var p: P = f(P(x: 1))
        let saved: List(P) = [p]
        var i = 0
        while i < 100 {
            p = f(P(x: p.x + 1))
            i = i + 1
        }
        return p.x + saved(0).x
    }
}
AX
expect_value rebound '' 102
compile_value exhaust <<'AX'
P { x: Integer }
main: Integer -> Integer ! {} = {
    n => {
        var p = P(x: 0)
        while p.x < 32768 {
            p = P(x: p.x + 1)
        }
        return 0
    }
}
AX
expect_value exhaust '' 70
reject_value forgeReplacement "$point" 'var p = f(P(x: 1)); p = 1; return p.x'
reject_value immutableCopy "$point" 'var p = f(P(x: 1)); let copy = p; copy = p; return copy.x'
reject_value wrongReturned "$point Q { x: Integer }" 'var q = Q(x: 0); q = f(P(x: 5)); return q.x'
reject_value wrongAnnotation "$point Q { x: Integer }" 'var q: Q = f(P(x: 5)); return q.x'
reject_value listReplacement "$point" 'var p = f(P(x: 1)); let xs: List(Integer) = [1]; p = xs; return p.x'
compile_value choice <<'AX'
Verdict = {pass, pending}
first: Verdict = pass
Box { result: Verdict = pass }
grade: Verdict -> Integer ! {} = { pass => 7 pending => 2 }
main: Integer -> Integer ! {} = {
    n => {
        pass
        let box = Box()
        return grade(first) + grade(box.result) + grade(pass)
    }
}
AX
expect_value choice '' 21
reject_value duplicateChoice 'V = {pass, pass}' 'return 0'
reject_value wrongChoice 'V = {pass, pending} W = {done}' 'let w: W = pass; return 0'
reject_value missingChoice '' 'return pass'
reject_value reservedPass '' 'let pass = 1; return pass'
printf '%s record value checks passed for target %s\n' "$checks" "$target"
