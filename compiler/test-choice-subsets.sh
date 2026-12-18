#!/usr/bin/env bash
# Finite subsets share an ordinal space, never an unchecked cast.
set -euo pipefail
if [[ $# != 3 || ! -d $3 ]]; then
    echo "usage: $0 compiler target-digit scratch-directory" >&2
    exit 2
fi
compiler=$1
case "$2" in
    1) platform=x86_64-linux; flags=() ;;
    2) platform=aarch64-linux; flags=() ;;
    3) platform=x86_64-macos; flags=(-arch x86_64) ;;
    4) platform=arm64-macos; flags=(-arch arm64) ;;
    *) exit 2 ;;
esac
root=$(cd "$(dirname "$0")/.." && pwd)
dir=$(mktemp -d "$3/axiom-subsets.XXXXXXXX")
export TMPDIR="$dir"
echo "Axiom finite subsets for $platform in $dir"
checks=0
run_subset() {
    local status=0
    "$compiler" check "$@" > "$dir/notice" || { head -3 "$dir/notice" >&2; exit 1; }
    "$compiler" compile --target "$platform" "$@" > "$dir/code.s" || {
        head -3 "$dir/code.s" >&2
        exit 1
    }
    "${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/code.s" -o "$dir/code"
    ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/code" </dev/null > "$dir/output" || status=$?
    if [[ $status != 42 || -s "$dir/output" ]]; then
        echo "Expected silent exit 42, got $status from $*" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

reject_subset() {
    local status=0
    "$compiler" check "$@" > "$dir/check" || status=$?
    if [[ $status != 1 || $(wc -l < "$dir/check") -ne 1 ]] ||
        ! grep -Eq 'axiomc [0-9]+:[0-9]+  .+' "$dir/check"; then
        echo "Expected a single diagnostic from $*" >&2
        head -3 "$dir/check" >&2
        exit 1
    fi
    status=0
    "$compiler" compile --target "$platform" "$@" > "$dir/bad.s" || status=$?
    if [[ $status != 1 ]] || ! cmp "$dir/check" "$dir/bad.s"; then
        echo "Expected matching rejection before assembly from $*" >&2
        exit 1
    fi
    checks=$((checks + 1))
}

# This is the unmodified library, including the three unanswered contracts.
"$compiler" check --project "$root" examples/workflow.axiom > "$dir/notice"
cat > "$dir/want" <<'TXT'
examples/workflow.axiom open function Shop.charge
examples/workflow.axiom open function Shop.reserve
examples/workflow.axiom open function Shop.ship
Native declarations checked with 3 open.
TXT
cmp "$dir/want" "$dir/notice"
checks=$((checks + 1))

# The ordinal of waiting is 2 even in a pair or a singleton.
cat > "$dir/result.ax" <<'AX'
Order = {small, large}
Result = {shipped, refused, waiting}
AX
cat > "$dir/body.ax" <<'AX'
import { Order, Result, small, large, shipped, refused, waiting } from "./result.ax"
known: Result = waiting
only: {waiting} = -> known
later: {waiting, shipped} = -> only
full: Result = -> later
Ticket { state: {shipped, waiting} = -> later }
Ticket queued {}
ship: Order -> {shipped, waiting} ! {} = { small => shipped large => waiting }
finish: Order -> Result ! {} = { order => ship(order) }
pair: {waiting, shipped} -> Integer ! {} = { waiting => 30 shipped => 12 }
single: {waiting} -> {waiting, shipped} ! {} = { x => x }
score: Result -> Integer ! {} = { shipped => 12 refused => 1 waiting => 30 }
matchShip: Order -> Integer ! {} = {
    order => match ship(order): {waiting, shipped} {
        shipped => 12
        waiting => 30
    }
}
argument: ({waiting, shipped}, Order) -> Result ! {} = {
    (x, order) in ({shipped, waiting}, Order) => x
}
items: List({shipped, waiting}) -> Result ! {} = { sequence => sequence(1) }
main: Integer -> Integer ! {} = {
    n => {
        var state: {shipped, waiting} = shipped
        state = single(known)
        if state != waiting or full != waiting or known != only { return 1 }
        if queued.state != waiting or Ticket().state != waiting { return 2 }
        if finish(large) != waiting or finish(small) != shipped { return 3 }
        if pair(state) != 30 or pair(shipped) != 12 { return 4 }
        if score(ship(large)) != 30 or score(single(waiting)) != 30 { return 5 }
        if matchShip(small) != 12 or matchShip(large) != 30 { return 6 }
        if argument(ship(large), small) != waiting { return 7 }
        let values: List({waiting, shipped}) = [ship(small), state]
        if items(values) != waiting { return 8 }
        return pair(ship(small)) + score(finish(large))
    }
}
AX
{ cat "$dir/result.ax"; sed '/^import /d' "$dir/body.ax"; } > "$dir/full.ax"
run_subset "$dir/full.ax"
run_subset --units "$dir/result.ax" "$dir/body.ax"
run_subset --project "$dir" body.ax

# A renamed first member fixes the owner even when another spelling is
# shared. Qualified references keep that owner's original ordinal.
cat > "$dir/group.ax" <<'AX'
Result = {sent, denied, pending}
Other = {pending, later}
AX
cat > "$dir/client.ax" <<'AX'
import { sent as done, pending } from "./group.ax"
import * as G from "./group.ax"
pick: Bool -> {done, pending} ! {} = { true => pending false => done }
forward: {G.sent, G.pending} -> G.Result ! {} = { x => x }
rank: G.Result -> Integer ! {} = { G.sent => 1 G.denied => 2 G.pending => 42 }
main: Integer -> Integer ! {} = { n => rank(forward(pick(true))) }
AX
run_subset --project "$dir" client.ax

# The entry imports no member names. A field can only use the labels of
# its own declared subset, also when the rendering pass replays the body.
cat > "$dir/parts.ax" <<'AX'
Result = {shipped, refused, waiting}
Ticket { state: {shipped, waiting} = waiting }
Destination
Destination Out {
    Ticket = "$state"
}
AX
for state in default shipped waiting refused; do
    {
        echo 'import { Ticket, Out } from "./parts.ax"'
        if [[ $state == default ]]; then
            echo 'Ticket "item" {}'
        else
            printf 'Ticket "item" { state = %s }\n' "$state"
        fi
    } > "$dir/view.ax"
    status=0
    "$compiler" render --project "$dir" view.ax > "$dir/view" || status=$?
    if [[ $state == refused ]]; then
        [[ $status == 1 && $(wc -l < "$dir/view") -eq 1 ]]
        grep -Fq 'Expected a valid field' "$dir/view"
    else
        [[ $status == 0 ]]
        printf '%s\n' "${state/default/waiting}" | cmp - "$dir/view"
    fi
    checks=$((checks + 1))
done

# A type-only import supplies an otherwise unbound subset. A second
# alias is harmless. A distinct, equally valid owner is ambiguous.
cat > "$dir/infer.ax" <<'AX'
import { Result, Result as Same } from "./result.ax"
ship: Bool -> {shipped, waiting} ! {} = { true => waiting false => shipped }
rank: Same -> Integer ! {} = { shipped => 1 refused => 2 waiting => 42 }
main: Integer -> Integer ! {} = { n => rank(ship(true)) }
AX
run_subset --project "$dir" infer.ax
echo 'Other = {shipped, waiting}' > "$dir/other.ax"
{ echo 'import { Other } from "./other.ax"'; cat "$dir/infer.ax"; } > "$dir/ambiguous.ax"
reject_subset --project "$dir" ambiguous.ax
sed 's/true => waiting/true => refused/' "$dir/infer.ax" > "$dir/extra.ax"
reject_subset --project "$dir" extra.ax

# Reuse the top bit of the largest allowed finite type.
awk 'BEGIN {
    printf "All = {"
    for (i = 0; i < 62; i++) printf "%sk%d", (i ? ", " : ""), i
    print "}\nhigh: {k0, k61} -> Integer ! {} = { k0 => 3 k61 => 42 }"
    print "main: Integer -> Integer ! {} = { n => high(k61) }"
}' > "$dir/high.ax"
run_subset "$dir/high.ax"

bad_subset() {
    cp "$dir/result.ax" "$dir/bad.ax"
    printf '%s\nmain: Integer -> Integer ! {} = { n => 0 }\n' "$1" >> "$dir/bad.ax"
    reject_subset "$dir/bad.ax"
    reject_subset --project "$dir" bad.ax
}
bad_subset 'bad: {shipped, waiting} = refused'
bad_subset 'bad: {waiting, waiting} = waiting'
bad_subset 'bad: {shipped, small} = shipped'
bad_subset 'known: Result = refused
bad: {shipped, waiting} = -> known'
bad_subset 'bad: Bool -> {shipped, waiting} ! {} = { true => refused false => shipped }'
bad_subset 'bad: Result -> {shipped, waiting} ! {} = { x => x }'
bad_subset 'bad: {shipped, waiting} -> {shipped} ! {} = { x => x }'
bad_subset 'bad: {shipped, waiting} -> Integer ! {} = { shipped => 1 }'
bad_subset 'bad: {shipped, waiting} -> Integer ! {} = { shipped => 1 waiting => 2 refused => 3 }'
bad_subset 'bad: {shipped, waiting} -> Integer ! {} = { waiting => 1 waiting => 2 }'
bad_subset 'bad: {waiting} -> Integer ! {} = { refused => 1 }'
bad_subset 'bad: List({shipped, waiting}) -> List(Result) ! {} = { xs => xs }'
bad_subset 'bad: List(Result) -> List({shipped, waiting}) ! {} = { xs => xs }'
bad_subset 'bad: {shipped, waiting} | Integer -> Integer ! {} = { x => 1 }'
bad_subset 'bad: ({shipped, waiting}, Order) -> Integer ! {} = { (shipped, small) => 1 }'
bad_subset 'bad: ({shipped, waiting}, Order) -> Integer ! {} = { (x, y) in (Result, Order) => 1 }'
bad_subset 'bad: {waiting} -> Integer ! {} = { x => match x: Result {
    shipped => 1 refused => 2 waiting => 3
} }'
bad_subset 'Ticket { state: {shipped, waiting} = refused }'
bad_subset 'Other = {shipped, waiting}
bad: {shipped} = shipped'
bad_subset 'f: Bool -> {once, twice} ! {} = { true => once false => twice }
bad: {once} = once'

# This generator requires named finite types. Never publish a wider type.
cat "$dir/result.ax" > "$dir/no-widen.ax"
echo 'f: {shipped, waiting} -> Result ! {} = { x => x }' >> "$dir/no-widen.ax"
"$compiler" check "$dir/no-widen.ax" > "$dir/check"
status=0
"$compiler" gen "$dir/no-widen.ax" --to typescript > "$dir/reject" || status=$?
[[ $status == 1 && $(wc -l < "$dir/reject") -eq 1 ]]
grep -Fq 'Unsupported TypeScript' "$dir/reject"
checks=$((checks + 1))
echo "$checks finite subset checks passed for $platform"
