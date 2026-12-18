#!/usr/bin/env bash
# Native checks for explicit finite distributions in files and workspaces.
# Compare the exact set of rule codes with multiplicity. The two readers
# need not emit independent findings in the same order.
set -euo pipefail
if [[ $# != 2 || ! -d $2 ]]; then
    echo "usage: $0 compiler scratch-directory" >&2
    exit 2
fi
compiler=$1
dir=$(mktemp -d "$2/axiom-dist.XXXXXXXX")
export TMPDIR="$dir"
export LC_ALL=C
p="$dir/models"
mkdir "$p"
echo "Finite distribution tests in $dir"
checks=0

verify() {
    local name=$1 mode=$2 status=0 expected=0
    shift 2
    if [[ -s "$dir/$name.codes" ]]; then expected=1; fi
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$compiler" "$mode" "$@" > "$dir/$name.$mode" || status=$?
    awk 'match($0, /distribution-[a-z-]+/) { print substr($0, RSTART, RLENGTH) }' \
        "$dir/$name.$mode" | sort > "$dir/actual"
    if [[ $status != "$expected" || ! -s "$dir/$name.$mode" ]] ||
       ! diff -u "$dir/$name.codes" "$dir/actual"; then
        echo "$name $mode expected status $expected and the listed codes, got $status" >&2
        head -12 "$dir/$name.$mode" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

table() {
    local name=$1 code
    shift
    cat > "$p/$name.ax"
    for code in "$@"; do printf 'distribution-%s\n' "$code"; done | sort > "$dir/$name.codes"
    verify "$name" values "$p/$name.ax"
    verify "$name" workspace "$p" "$name.ax"
}

# Original examples from crates/axiom-core/src/probability.rs.
table draw <<'AX'
Dist draw {
    Outcomes = {
        one, two, three, four
    }
    one: Probability = 0.1
    two: Probability = 0.2
    three: Probability = 0.700000000000000000000
    four: Probability = 0
}
AX
table namespace <<'AX'
namespace Dice {
    Dist roll {
        a: Probability = 0.000000000000000001
        b: Probability = 0.999999999999999999
    }
}
AX
table documented <<'AX'
Probability = Number & 0..1
Dist dieRoll {
    Outcomes = {hit, miss}
    hit: Probability = 0.25
    miss: Probability = 0.75
}
AX
table excess total <<'AX'
Dist roll {
    a: Probability = 0.000000000000000001
    b: Probability = 1
}
AX
table empty total <<'AX'
Dist roll {}
AX
table coverage duplicate unexpected-outcome missing-outcome <<'AX'
Dist roll {
    Outcomes = {a, b}
    a: Probability = 0.5
    a: Probability = 0.5
    c: Probability = 0.5
}
AX
table weights probability probability probability <<'AX'
Dist roll {
    a: Probability = 1.01
    b: Probability = 0.0000000000000000001
    c: Probability = 1e-1
}
AX
table bare <<'AX'
Dist placeholder
Color palette {
    red: Probability = 0.2
}
AX

# Weights have at most 18 significant fractional places after removing
# trailing zeroes. A sum above one stays above one, even for many rows.
table short total <<'AX'
Dist short { a: Probability = 0.999999999999999999 }
AX
table many total <<'AX'
Dist many {
    a: Probability = 1, b: Probability = 1, c: Probability = 1
    d: Probability = 1, e: Probability = 1, f: Probability = 1
    g: Probability = 1, h: Probability = 1, i: Probability = 1
    j: Probability = 1, k: Probability = 1
}
AX
table padding <<'AX'
Dist padded {
    a: Probability = 000000001.00000000000000000000000000000
    b: Probability = 00.000000000000000000000000000000000
}
AX
table pastOne probability <<'AX'
Dist tail { a: Probability = 1.000000000000000000000000000001 }
AX
table precise <<'AX'
Dist precise
{
    a: Probability = 0.999999999999999999000
    b: Probability = 0.000000000000000001000
}
AX
table huge probability <<'AX'
Dist large { a: Probability = 99999999999999999999999999999999999 }
AX

# Outcomes is optional, unique and nonempty. A malformed declaration
# does not become the effective set. Coverage ignores declaration order.
table late <<'AX'
Dist later { /* one */ a: Probability = 1; b: Probability = 0, Outcomes = {b, a} }
AX
table repeated outcomes <<'AX'
Dist draw {
    Outcomes = {a}
    Outcomes = {b}
    a: Probability = 1
}
AX
table malformed outcomes outcomes outcomes <<'AX'
Dist invalid {
    Outcomes = {}
    Outcomes = {a, a}
    Outcomes = {a,}
    a: Probability = 0.5
}
AX
table recovered outcomes unexpected-outcome missing-outcome <<'AX'
Dist recovered {
    Outcomes = {bad, bad}
    Outcomes = {a}
    b: Probability = 0
}
AX
table omitted missing-outcome missing-outcome <<'AX'
Dist omitted { Outcomes = {a, b, c}, b: Probability = 1 }
AX
table invalidPresent probability <<'AX'
Dist seen { Outcomes = {a}, a: Probability = nope }
AX
table repeatedInvalid duplicate <<'AX'
Dist twice { a: Probability = 0.5, a: Probability = 1.1 }
AX

# Check row boundaries and token kinds. Signs are separate tokens,
# while exponent notation is one numeric token with invalid spelling.
table identifier outcomes entry entry entry entry <<'AX'
Dist literal {
    Outcomes = {true, false, null, "word"}
    true: Probability = 0.1
    false: Probability = 0.2
    null: Probability = 0.3
    "word": Probability = 0.4
}
AX
table quoted outcomes entry <<'AX'
Dist names { Outcomes = {"a"}, "a": Probability = 1 }
AX
table literalWeight probability probability probability <<'AX'
Dist quoted {
    a: Probability = "1"
    b: Probability = false
    c: Probability = weight
}
AX
table signed entry entry <<'AX'
Dist roll { a: Probability = -1, b: Probability = +0.5 }
AX
table syntax entry entry entry entry <<'AX'
Dist roll {
    missing = 1
    wrong: Number = 0.5
    blank: Probability
    grouped: Probability = choose(0, 1)
}
AX
table brokenRow entry missing-outcome <<'AX'
Dist roll { Outcomes = {a, b}, a: Probability = 1, b = 0 }
AX

# A bad row suppresses the total diagnostic only in that distribution.
# No other type, target, or draft becomes a distribution by spelling.
table independent entry total <<'AX'
Dist broken { x = 1 }
Dist wrong { x: Probability = 0 }
Dist ready { x: Probability = 1 }
AX
table excluded <<'AX'
"Dist" quoted {}
Models.Dist qualified {}
now Dist {}
target Dist Planned {}
AX
# Spelled in two parts, so `npm run public` reads this script as a test, not a draft.
draft_mark='@'draft
table draft <<AX
${draft_mark}
Dist ignored {}
AX

# Follow a local import in workspace mode only.
printf 'import { roll } from "./empty.ax"\n' > "$p/use.ax"
printf 'distribution-total\n' > "$dir/use.codes"
verify use workspace "$p" use.ax
grep -q 'empty.ax' "$dir/use.workspace"
echo "$checks finite distribution checks passed"
