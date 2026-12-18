#!/usr/bin/env bash
# Native record constants, checked both before emission and when executed.
# Same compiler, target, disk-backed scratch, CC and AXIOM_RUNNER as test.sh.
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
dir=$(mktemp -d "$3/axiom-named-records.XXXXXXXX")
export TMPDIR="$dir"
echo "Named record target $target, test files in $dir"
checks=0

run_record() {
    local name=$1 code=$2 output=$3 actual=0
    shift 3
    "$compiler" check "$@" > "$dir/$name.check" || {
        head -3 "$dir/$name.check" >&2
        exit 1
    }
    printf 'Native contracts and bodies checked.\n' | cmp - "$dir/$name.check"
    "$compiler" compile --target "$platform" "$@" > "$dir/$name.s" || {
        head -3 "$dir/$name.s" >&2
        exit 1
    }
    "${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/$name.s" -o "$dir/$name.bin"
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/$name.bin" < /dev/null > "$dir/$name.out" || actual=$?
    if [[ $actual != "$code" ]] || ! printf '%b' "$output" | cmp - "$dir/$name.out"; then
        echo "$name expected exit $code and exact output, received $actual" >&2
        exit 1
    fi
    checks=$((checks + 1))
}
run_file() {
    cat > "$dir/$1.ax"
    run_record "$1" "$2" "$3" "$dir/$1.ax"
}

# Each invalid declaration must fail without a runtime trap. The two
# commands must emit the same diagnostic and no partial assembly.
reject_record() {
    local name=$1 code=0
    shift
    "$compiler" check "$@" > "$dir/$name.check" || code=$?
    if [[ $code != 1 || $(wc -l < "$dir/$name.check") -ne 1 ]] ||
       ! grep -Eq '(^| )axiomc [0-9]+:[0-9]+ ' "$dir/$name.check"; then
        echo "$name expected one source diagnostic, received exit $code" >&2
        head -3 "$dir/$name.check" >&2
        exit 1
    fi
    code=0
    "$compiler" compile --target "$platform" "$@" > "$dir/$name.reject" || code=$?
    if [[ $code != 1 ]] || ! cmp "$dir/$name.check" "$dir/$name.reject"; then
        echo "$name expected compilation to stop before emitting assembly" >&2
        head -3 "$dir/$name.reject" >&2
        exit 1
    fi
    checks=$((checks + 1))
}
reject_file() {
    printf '%s\nmain: Integer -> Integer ! {} = { arg => { %s } }\n' \
        "$2" "${3:-return 0}" > "$dir/$1.ax"
    reject_record "$1" "$dir/$1.ax"
}

# Declared copies and explicit pointers share the same type. Asymmetric
# values and a reversed initializer expose field-order and offset mistakes.
point='Point { x: Integer, y: Natural = 3 }
Point origin { x = 5 }'
pair="$point
copy: Point = origin
alias: Point = -> origin
Point other { y = 0, x = 13 }
Pair { a: Point, b: Point }
Pair pair { b = copy, a = other }"
run_file nested 43 '' <<AX
$pair
Pair same { b = copy, a = origin }
Box { id: Integer, pair: Pair }
Box box { pair = pair, id = 7 }
take: Pair -> Point ! {} = { p => p.b }
getPair: Integer -> Pair ! {} = { n => pair }
main: Integer -> Integer ! {} = {
    n => {
        let p: Point = alias
        let items: List(Point) = [origin, copy, alias, pair.a]
        if p.x != 5 or items(3).y != 0 or items(2).y != 3 { return 1 }
        if pair.a.x != 13 or take(pair).x != 5 { return 2 }
        if same.a.y != 3 or same.b.x != 5 { return 3 }
        return box.id + box.pair.a.x + getPair(0).b.y + 4 * copy.x
    }
}
AX

run_file scalars 0 'café -2.25 0.125\n' <<'AX'
Tone = {plain, loud}
Even = -10..10 by 2
name: Text = "café"
rate: Number = -2.25
base: Even = -4
yes: Bool = true
Info {
    label: Text = "unchanged"
    amount: Number = 0.125
    active: Bool = false
    tone: Tone = plain
    weight: Even = -> base
    upper: Integer = 9223372036854775807
    lower: Integer = -9223372036854775808
}
Info defaults {}
Info chosen { tone = loud, active = -> yes, amount = -> rate, label = -> name, weight = 0 }
Info direct { label = "ok", amount = 1.5, active = true, weight = -8 }
main: Integer -> Integer ! {Terminal} = {
    n => {
        if defaults.active or defaults.tone != plain or defaults.weight != -4 { return 1 }
        if defaults.label != "unchanged" or defaults.lower + defaults.upper != -1 { return 2 }
        if not chosen.active or chosen.tone != loud or chosen.weight != 0 { return 3 }
        if direct.label != "ok" or direct.weight != -8 or direct.amount != 1.5 { return 4 }
        out(chosen.label)
        put(32)
        decimal(chosen.amount)
        put(32)
        decimal(defaults.amount)
        put(10)
        return 0
    }
}
AX

run_file roles 12 '' <<'AX'
Point { x: Integer }
now Point { x = 1 }
target Point next { x = 2 }
main: Integer -> Integer ! {} = { n => now.x * 10 + next.x }
AX
# These two roles are contextual. The compiler itself declares target.
run_file ordinary 18 '' <<'AX'
target: Integer -> Integer ! {} = { n => n * 2 }
now: Integer = 9
main: Integer -> Integer ! {} = { n => target(now) }
AX

# Literal loading must preserve the full signed word. Adding one later
# crosses a checked boundary before the program can perform an effect.
run_file overflow 70 '' <<'AX'
Limit { n: Integer }
Limit edge { n = 9223372036854775807 }
main: Integer -> Integer ! {Terminal} = { n => decimal(edge.n + 1) }
AX

# Each copy pushes a typed value and releases every temporary on use.
{
    printf '%s\n' "$point"
    echo 'main: Integer -> Integer ! {} = { n => {'
    echo '    var sum = 0'
    for ((i=0; i<40; i++)); do echo '    sum = sum + origin.x'; done
    echo '    return sum'
    echo '} }'
} | run_file repeated 200 ''

# A packed record has at most 31 leaves, independently of nesting.
fields='f0: Integer'
values='f0 = 1'
for ((i=1; i<=30; i++)); do
    fields="$fields, f$i: Integer"
    values="f$i = $((i+1)), $values"
done
wide="Wide { $fields }
Wide full { $values }
keep: (Integer, Integer, Integer, Integer, Integer, Wide) -> Wide ! {} = {
    (a, b, c, d, e, w) => w
}"
expr=full
for ((i=0; i<6; i++)); do expr="keep(1, 2, 3, 4, 5, $expr)"; done
# Three pending additions, thirty arguments and thirty-one leaves
# fill all 64 operand slots. One more pending addition is too many.
run_file full 48 '' <<AX
$wide
main: Integer -> Integer ! {} = { n => full.f0 + (full.f15 + (0 + $expr.f30)) }
AX
reject_file stack "$wide" "return full.f0 + (full.f15 + (0 + (1 + $expr.f30)))"
grep -q '64 operand slots' "$dir/stack.check"
reject_file tooWide "Wide { $fields, f31: Integer }
Wide full { f31 = 32, $values }" 'return full.f31'
reject_file tooWideNested "$wide
Envelope { tag: Integer, w: Wide }
Envelope whole { w = full, tag = 1 }" 'return whole.w.f30'

# One descriptor triple and 846 scalar pairs fill the 1,695-word
# declaration region exactly. A reference uses no additional pair.
{
    echo 'Marker { value: Integer }'
    for ((i=0; i<846; i++)); do echo "Marker m$i { value = $i }"; done
    echo 'first: Marker = -> m0'
} > "$dir/capacity.ax"
entry='main: Integer -> Integer ! {} = { n => m845.value - m800.value + first.value }'
{ cat "$dir/capacity.ax"; echo "$entry"; } | run_file capacityFull 45 ''
{ cat "$dir/capacity.ax"; echo 'Marker extra { value = 846 }'; echo "$entry"; } > "$dir/extra.ax"
reject_record capacityOver "$dir/extra.ax"
grep -q 'limit exceeded' "$dir/capacityOver.check"

# Earlier declarations only. The record type, its identity, the field
# set, and the value kind all need to agree before any body is emitted.
reject_file missing "$point
Point missing {}"
reject_file repeatedField "$point
Point invalid { x = 1, x = 2 }"
reject_file unknownField "$point
Point invalid { x = 1, z = 2 }"
reject_file colon "$point
Point invalid { x: 5 }"
reject_file trailing "$point
Point invalid { x = 1, }"
reject_file duplicateName "$point
Point origin { x = 1 }"
reject_file badNatural "$point
Point invalid { x = 1, y = -1 }"
reject_file badStep 'Even = 0..10 by 2
Box { n: Even }
Box bad { n = 3 }'
reject_file badAlias 'base: Integer = -1
Box { n: Natural }
Box bad { n = -> base }'
reject_file badEnum 'Tone = {plain, loud}
Other = {cold, warm}
Box { t: Tone }
Box bad { t = cold }'
reject_file badText 'Box { s: Text }
Box bad { s = 0 }'
reject_file badBool 'Box { b: Bool }
Box bad { b = 1 }'
reject_file badNumber 'Box { n: Number }
Box bad { n = "1.25" }'
reject_file forged "$point
bad: Point = 0"
reject_file wrongType "$point
Dot { x: Integer, y: Natural = 3 }
bad: Dot = origin"
reject_file forward 'Point { x: Integer }
Box { p: Point }
Box box { p = later }
Point later { x = 5 }'
reject_file unknownRecord "$point
missing: Point = absent"
reject_file nestedType "$pair
Pair bad { a = pair, b = origin }"
reject_file incomplete "$pair
Pair bad { a = alias }"
reject_file missingTarget "$point
target Point { x = 1 }"
reject_file secondNow "$point
now Point { x = 1 }
now Point { x = 2 }"
reject_file effect "$point
Point bad { x = get(0) }"
reject_file leak "$point" 'return origin'
reject_file scalar "$point" 'return origin + 1'
reject_file mutable "$point" 'origin.x = 9; return origin.x'
reject_file wrongLeaf "$pair" 'return pair.a.missing'

# Imports preserve nominal identity, including declarations with qualified
# types. Local Point has the same shape, but cannot stand in for Geo.Point.
p="$dir/project"
mkdir "$p"
printf '%s\n' "$point" > "$p/geo.ax"
cat > "$p/main.ax" <<'AX'
import * as Geo from "./geo.ax"
import { Point as Dot, origin as first } from "./geo.ax"
Point { x: Integer, y: Natural = 3 }
Point origin { x = 99 }
Geo.Point marker { x = 10 }
now Geo.Point { x = 8 }
target Dot next { x = 7 }
saved: Dot = -> Geo.origin
Pair { a: Dot, b: Geo.Point }
Pair route { b = marker, a = first }
main: Integer -> Integer ! {} = {
    n => {
        if Geo.origin.x != 5 or origin.x != 99 { return 1 }
        if saved.y != 3 or next.x != 7 or now.x != 8 { return 2 }
        return route.b.x * 10 + route.a.x
    }
}
AX
run_record project 105 '' --project "$p" main.ax
cat > "$p/wrong.ax" <<'AX'
import * as Geo from "./geo.ax"
Point { x: Integer, y: Natural = 3 }
bad: Point = Geo.origin
main: Integer -> Integer ! {} = { n => bad.x }
AX
reject_record cross --project "$p" wrong.ax
grep -q '^wrong.ax axiomc 3:' "$dir/cross.check"
cat > "$p/broken.ax" <<'AX'
from "./geo.ax" import Point
Point bad { y = 9 };
AX
cat > "$p/use.ax" <<'AX'
import * as Broken from "./broken.ax"
main: Integer -> Integer ! {} = { n => n }
AX
reject_record dependency --project "$p" use.ax
grep -q '^broken.ax axiomc 2:' "$dir/dependency.check"
repo=$(cd "$(dirname "$0")/.." && pwd)
run_record readings 0 'window 1 25\nwindow 1 24\n1\n' --project "$repo" compiler/readings.ax
echo "$checks named record checks passed for target $target"
