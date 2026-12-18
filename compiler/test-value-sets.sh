#!/usr/bin/env bash
# Check exact member arithmetic through both structural entry points.
set -euo pipefail
if [[ $# != 2 || ! -d $2 ]]; then
    echo "usage: $0 compiler scratch-directory" >&2
    exit 2
fi
compiler=$1
dir=$(mktemp -d "$2/axiom-value-sets.XXXXXXXX")
export TMPDIR="$dir"
checks=0

expect_sets() {
    local file=$1 checked=$2 unknown=$3 invalid=$4 expected=0 actual
    if [[ $invalid != 0 ]]; then expected=1; fi
    cat > "$dir/$file.ax"
    # A bad prefix identifies exactly the assignments that must fail.
    awk '/^bad[A-Za-z0-9]*:/ {sub(/:.*/, "", $1); print $1}' "$dir/$file.ax" > "$dir/want"
    [[ $(wc -l < "$dir/want") -eq $invalid ]]
    for mode in values workspace; do
        local args=("$dir/$file.ax")
        if [[ $mode == workspace ]]; then args=("$dir" "$file.ax"); fi
        actual=0
        ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$compiler" "$mode" "${args[@]}" > "$dir/result" || actual=$?
        if [[ $mode == values ]]; then
            summary="scalar assignments only: checked $checked, open $unknown, invalid $invalid"
        else
            summary="scalar values checked $checked, open findings $unknown, invalid values $invalid"
        fi
        if [[ $expected != "$actual" ]] || ! grep -Fxq "$summary" "$dir/result"; then
            echo "Expected status $expected and $summary for $file ($mode)" >&2
            head -n 8 "$dir/result" >&2
            exit 1
        fi
        awk '/invalid-value/ {print $NF}' "$dir/result" | diff -u "$dir/want" -
        checks=$((checks + 1))
    done
}

# The cases mirror the paired Rust membership tests.
# Unit has no scalar predicate. A missing name is a structural failure.
expect_sets pending 2 4 3 <<'AX'
badA: Unit \ Integer = 3
badB: Unit ∩ Text = 3
a: Unit ∪ Integer = 3
b: Unit & Integer = 3
c: Unit ∖ Text = 3
badC: (Unit | Unit) ∖ ℤ = 3
d: Integer | Unknown = 3
e: Missing & Text = 3
f: {"∖", "∪", "∩"} = "∖"
AX

# Declaring a set supplies a domain, not a scalar predicate.
expect_sets opaque 2 4 2 <<'AX'
Pending
Choice = Pending | {1}
a: Choice = 1
b: Choice = 2
c: Pending & Integer = 2
d: Integer \ Pending = 2
e: Pending = 2
f: Pending | Integer = 2
badA: Pending & Text = 2
badB: Pending \ Integer = 2
AX

expect_sets sketch 6 0 6 <<'AX'
Size = 0..10
Shifted = Size + 10
Pair = {1, 2} * 3
Both = (0..9 | 20..29) + 1
Odd = Natural * 2 + 1
Half = 0..10 by 2 * 0.5
Down = 1..3 * -1
good1: Shifted = 15
bad1: Shifted = 9
good2: Pair = 6
bad2: Pair = 2
good3: Both = 25
bad3: Both = 15
good4: Odd = 7
bad4: Odd = 8
good5: Half = 3
bad5: Half = 2.5
good6: Down = -2
bad6: Down = 2
AX

# A negative factor reverses the actual lattice, including an upper
# endpoint that was not reachable. Operations following a primary apply
# left to right. Nested aliases and both arms see the pending suffix.
expect_sets nested 15 0 11 <<'AX'
A = 0..5 by 2 * -1
B = -0.5..0.7 by 0.5 * -2
C = ({1, 2} | (3..6 by 0.5)) + 0.1 * 2
D = (0..10 by 1 & 1..5 \ {3}) + 4
E = D * -1
F = {-1.25,0.16,3} * -0.04 - -0.2
G = ..2.7 by 0.5 * -3
goodA1: A = -4
goodA2: A = 0
badA1: A = -5
badA2: A = -3
goodB1: B = -1
goodB2: B = 1
badB: B = -1.4
goodC1: C = 2.2
goodC2: C = 7.2
badC: C = 3.2
goodD: D = 6
badD: D = 7
goodE: E = -9
badE: E = -7
goodF1: F = 0.25
goodF2: F = 0.1936
badF: F = 0.24
goodG1: G = -7.5
goodG2: G = 1.5
badG: G = -8.1
goodNatural: ℕ * 2 + 1 = 9
badInteger: ℤ * 3 = 1
goodReal: ℝ * 3.5 = 4
goodUnion: ({1} ∪ {2}) + 1 = 2
badIntersection: ({2, 3} ∩ {3}) * 2 = 4
badEmpty: ∅ * 0 = 0
AX

# A zero multiplier needs occupancy of the intersection itself. This also
# exercises saved aliases, nested grids and suffixes before and after zero.
expect_sets meet 7 3 7 <<'AX'
A = 1..100 by 4
B = 3..100 by 6
Both = A & B
Zeroes = Both * 0
goodOffset: Both = 9
goodNext: Both = 21
badBetween: Both = 15
goodZero: Zeroes = 0
badZero: Zeroes = 1
badDisjoint: (0..3 & 4..7) * 0 = 0
badOrigin: (0..100 by 4 & 3..100 by 6) * 0 = 0
badClip: (1..8 by 4 & 3..8 by 6) * 0 = 0
goodWindow: (Both & 7..10) * 0 + 2 = 2
badWindow: (Both & 10..20) * 0 + 2 = 2
goodDecimal: (0..1 by 0.0000012 & 0..1 by 0.0000018) * 0 = 0
goodNegative: ((A & B) * -2 & -20..-15) * 0 = 0
goodUpper: (..-3 by 5 & ..-2 by 6) * 0 = 0
badNested: (Both & (0..2 & 3..4)) * 0 = 0
openBig: (0..1 by 9223372036854775807 & 0..1 by 9223372036854775806) * 0 = 0
openText: (Text & Integer) * 0 = 0
openMissing: (UnknownGrid & A) * 0 = 0
AX

# Unsupported and oversized operations cannot silently round, wrap,
# terminate the checker or report that an empty intersection contains 0.
expect_sets unresolved 0 20 0 <<'AX'
a: ((1..5 by 2) \ {1,3,5}) * 0 = 0
c: Integer + 0.5 = 1
d: Integer * 2 + 1 = 3
e: Natural * -1 = -1
f: Natural by 0.5 = 2
g: 3..6 by 0 * -1 = 0
h: 6..3 * 0 = 0
i: Number / 2 = 0
j: {2, 3} % 2 = 0
k: Integer * Integer = 1
l: {9223372036854775807} + 1 = 9
m: {-9223372036854775807} - 1 = 9
n: 0..2 * 9223372036854775807 = 9
o: Integer * -9223372036854775808 = 9
p: {-9223372036854775807} * -9223372036854775807 = 9
q: 0..1 by 0.000000000000000001 * 0.1 = 0
r: 0..1 * 0.0000000000000000001 = 0
s: -9223372036854775807..9223372036854775807 by 0.1 = 4
t: ({red, blue} | 0..5) + 1 = 3
u: {1} * 0.2 + 9223372036854775807 = 1
AX

# A factor and a decimal scale can cancel before multiplication. No
# intermediate operation needs a floating point value.
expect_sets boundary 9 0 5 <<'AX'
product: {9000000000000000000} * 0.5 = 4500000000000000000
whole: {9223372036854775807} * -1 = -9223372036854775807
badWhole: {9223372036854775807} * -1 = 9223372036854775807
last: -9223372036854775807..9223372036854775807 by 9223372036854775807 * -1 = 0
zero: Natural * 0 = 0
badZero: {2, 3} * 0 = 1
badEmpty: {} * 0 = 0
shift: ({0} | {1}) * 0 + 2 = 2
fraction: {-0.10, 0.20} * 0.2 + 0.1 = 0.14
badFraction: {-0.10, 0.20} * 0.2 + 0.1 = 0.140000000000000001
gridPoint: 0..2 + 0.2 by 0.1 * 2 = 0.6
badGridPoint: 0..2 + 0.2 by 0.1 * 2 = 0.61
shifted: Integer - 5 = -9
right: {1, 2} + 1 * 3 = 6
AX

# An alias from a dependency must resolve within its own file.
printf 'Base = 2..8 by 2\nHalf = Base * 0.5\n' > "$dir/other.ax"
cat > "$dir/import.ax" <<'AX'
import { Half } from "./other.ax"
Base = {100}
a: Half + 1 = 5
b: Half + 1 = 2
AX
${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$compiler" values "$dir/import.ax" ./other.ax "$dir/other.ax" > "$dir/result"
grep -Fxq 'scalar assignments only: checked 2, open 0, invalid 0' "$dir/result"
${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$compiler" workspace "$dir" import.ax > "$dir/result"
grep -Fxq 'scalar values checked 2, open findings 0, invalid values 0' "$dir/result"
checks=$((checks + 2))

# English words become operators at the workspace boundary.
printf 'Axiom { notation = en }\n' > "$dir/axiom.ax"
printf 'Size = (0 through 9 union 20 through 29) plus 1\nx: Size = 21\n' > "$dir/words.ax"
${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$compiler" workspace "$dir" words.ax > "$dir/result"
grep -Fxq 'scalar values checked 1, open findings 0, invalid values 0' "$dir/result"
checks=$((checks + 1))
echo "$checks numeric set checks passed"
